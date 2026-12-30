readme_lines <- function() readLines(repo_path("README.md"), encoding = "UTF-8")

# lines between the mermaid fence and the next one
diagram_lines <- function(lines) {
  start <- match("```mermaid", lines)
  end <- which(lines == "```" & seq_along(lines) > start)[1]
  lines[(start + 1):(end - 1)]
}

matches <- function(pattern, text) unlist(regmatches(text, gregexpr(pattern, text, perl = TRUE)))

# the way github turns a heading into an anchor
heading_anchor <- function(lines) {
  # a comment in a shell block also starts with a hash
  lines <- lines[cumsum(startsWith(lines, "```")) %% 2 == 0]
  titles <- tolower(sub("^#+ ", "", grep("^#+ ", lines, value = TRUE)))
  gsub(" ", "-", gsub("[^a-z0-9 _-]", "", titles))
}

# links to files or headings that are not there
broken_links <- function(path) {
  # code can look like a link so it goes first
  text <- gsub("`[^`]*`", "", paste(readLines(path, encoding = "UTF-8"), collapse = "\n"), perl = TRUE)
  links <- matches("(?<=\\]\\()[^)\\s]+(?=\\))", text)
  links <- unique(links[!grepl("^https?://", links)])
  works <- vapply(links, function(link) {
    file <- sub("#.*", "", link)
    target <- if (nzchar(file)) file.path(dirname(path), file) else path
    if (!file.exists(target)) return(FALSE)
    !grepl("#", link) || sub(".*#", "", link) %in% heading_anchor(readLines(target, encoding = "UTF-8"))
  }, logical(1))
  links[!works]
}

test_that("a link to a missing file or heading is found", {
  dir <- withr::local_tempdir()
  page <- file.path(dir, "page.md")
  writeLines(c(
    "# Two words", "[a](#two-words) [b](page.md#two-words) [c](page.md) [d](https://example.com/none)",
    "[e](gone.md) [f](#three-words) [g](page.md#nope) `[h](code.md)`"
  ), page)
  expect_equal(broken_links(page), c("gone.md", "#three-words", "page.md#nope"))
})

test_that("every link in the docs goes somewhere", {
  pages <- c(repo_path("README.md"), repo_path("CHANGELOG.md"), list.files(repo_path("docs"), "[.]md$", full.names = TRUE))
  for (page in pages) expect_equal(broken_links(page), character(0), label = basename(page))
})

test_that("the diagram has every file in R once and nothing else", {
  drawn <- matches("[a-z_]+[.]R\\b", diagram_lines(readme_lines()))
  expect_equal(sort(drawn), sort(list.files(repo_path("R"))))
})

test_that("the diagram is grouped by the modules in the design", {
  design <- readLines(repo_path("docs", "DESIGN.md"), encoding = "UTF-8")
  listed <- design[section_rows(design, "Modules")]
  modules <- sub("^- ([a-z]+):.*", "\\1", grep("^- [a-z]+:", listed, value = TRUE))
  drawn <- sub("^ *subgraph ", "", grep("^ *subgraph ", diagram_lines(readme_lines()), value = TRUE))
  # the holdout came later and has its own group
  expect_setequal(drawn, c(modules, "holdout"))
})

test_that("every arrow joins two boxes and no box is left alone", {
  lines <- trimws(diagram_lines(readme_lines()))
  boxes <- sub("\\[.*", "", grep("^[a-z]+\\[", lines, value = TRUE))
  arrows <- grep("-->", lines, value = TRUE)
  ends <- unlist(strsplit(gsub("\\|[^|]*\\|", "", arrows), " *--> *"))
  expect_equal(anyDuplicated(boxes), 0)
  expect_setequal(ends, boxes)
})

test_that("the badge is for the main branch of the workflow that exists", {
  lines <- readme_lines()
  badge <- grep("badge.svg", lines, value = TRUE, fixed = TRUE)
  expect_length(badge, 1)
  expect_match(badge, "SameerIndrayan/dart-walkforward/actions/workflows/ci.yml/badge.svg?branch=main)", fixed = TRUE)
  # the click goes to the runs on main too
  expect_match(badge, "ci.yml?query=branch%3Amain)", fixed = TRUE)
  workflow <- readLines(repo_path(".github", "workflows", "ci.yml"))
  expect_true(all(c("  push:", "  pull_request:") %in% workflow))
})

test_that("every table and results file has the command that made it", {
  lines <- readme_lines()
  source_rows <- grep("^\\|", lines[section_rows(lines, "Where the numbers come from")], value = TRUE)[-(1:2)]
  # what was made then the command then the file
  cells <- lapply(strsplit(gsub("^\\| | \\|$", "", source_rows), " | ", fixed = TRUE), trimws)
  expect_true(all(lengths(cells) == 3))
  commands <- vapply(cells, `[`, character(1), 2)
  expect_true(all(grepl("Rscript|wc -l", commands)))
  named <- matches("(?<=`)[^`]+(?=`)", paste(vapply(cells, `[`, character(1), 1), collapse = " "))
  tables <- sub("^<!-- table: (.*) -->$", "\\1", trimws(grep("<!-- table: ", lines, value = TRUE, fixed = TRUE)))
  expect_equal(setdiff(tables, named), character(0))
  files <- matches("[a-z_]+[.]csv", vapply(cells, `[`, character(1), 3))
  expect_equal(setdiff(list.files(repo_path("results")), files), character(0))
})

test_that("every script the readme names is there", {
  scripts <- unique(matches("scripts/[a-z_-]+[.](R|sh|plist)", readme_lines()))
  expect_gt(length(scripts), 5)
  expect_equal(scripts[!file.exists(repo_path(scripts))], character(0))
})
