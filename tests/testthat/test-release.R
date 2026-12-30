changelog_lines <- function() readLines(repo_path("CHANGELOG.md"), encoding = "UTF-8")

release_notes <- function() readLines(repo_path("docs", "RELEASE_v1.0.0.md"), encoding = "UTF-8")

# version and date of every released heading
releases <- function(lines) {
  heads <- grep("^## \\[[0-9]", lines, value = TRUE)
  parts <- regmatches(heads, regexec("^## \\[([0-9]+[.][0-9]+[.][0-9]+)\\] - ([0-9]{4}-[0-9]{2}-[0-9]{2})$", heads))
  if (any(lengths(parts) != 3)) stop("bad release heading: ", heads[lengths(parts) != 3][1])
  # a day like the 31st of february turns into NA
  data.table(version = vapply(parts, `[`, "", 2), date = as.Date(vapply(parts, `[`, "", 3), format = "%Y-%m-%d"))
}

test_that("release headings are read and bad ones stop", {
  out <- releases(c("## [Unreleased]", "## [1.1.0] - 2027-02-03", "### Added", "## [1.0.0] - 2026-12-30"))
  expect_equal(out$version, c("1.1.0", "1.0.0"))
  expect_equal(out$date, as.Date(c("2027-02-03", "2026-12-30")))
  expect_error(releases("## [1.0.0]"), "bad release heading")
  expect_error(releases("## [1.0.0] - soon"), "bad release heading")
  expect_true(is.na(releases("## [1.0.0] - 2026-02-31")$date))
})

test_that("1.0.0 has one entry with a possible date", {
  out <- releases(changelog_lines())
  expect_equal(sum(out$version == "1.0.0"), 1)
  day <- out[version == "1.0.0", date]
  # it reports the holdout so it cannot be older than that
  opened <- as.Date(substr(fread(repo_path("data", "holdout_unlock.csv"), colClasses = "character")$unlocked_at, 1, 10))
  expect_gte(as.numeric(day), as.numeric(opened))
  # one day of slack for time zones
  expect_lte(as.numeric(day), as.numeric(Sys.Date()) + 1)
  # newest on top
  expect_false(is.unsorted(rev(out$date)))
})

test_that("the 1.0.0 entry has features fixes and known limits", {
  lines <- changelog_lines()
  start <- grep("^## \\[1[.]0[.]0\\]", lines)
  end <- c(which(startsWith(lines, "## ") & seq_along(lines) > start), length(lines) + 1)[1]
  entry <- lines[start:(end - 1)]
  parts <- split(entry, cumsum(startsWith(entry, "### ")))
  bullets <- vapply(parts, function(p) sum(startsWith(p, "- ")), integer(1))
  names(bullets) <- vapply(parts, `[`, "", 1)
  for (part in c("### Added", "### Fixed", "### Known limits")) expect_gt(bullets[[part]], 0)
})

test_that("the release notes have the date of the changelog", {
  day <- format(releases(changelog_lines())[version == "1.0.0", date])
  notes <- release_notes()
  expect_true(paste0("Released ", day, ".") %in% notes)
  expect_match(notes, paste0("version 1.0.0, ", day), all = FALSE, fixed = TRUE)
})

test_that("the numbers in the release notes come from the results", {
  results <- read_results(repo_path("results"), repo_path("data", "trial_log.csv"))
  held <- read_holdout(repo_path("data", "holdout_unlock.csv"), repo_path("results"))$summary[strategy == "forecast_change"]
  load <- results$summary[strategy == "forecast_change"]
  net_2022 <- results$daily[strategy == "forecast_change" & year(delivery_date) == 2022, sum(pnl)]
  facts <- c(
    sprintf("signal made %s after costs, with a Sharpe ratio of %s", money(load$net_pnl), plain(load$sharpe)),
    sprintf("the best of %d setups", results$overfit$trials),
    sprintf("its deflated Sharpe ratio is %s", chance(load$deflated_sharpe)),
    sprintf("2022 alone made %s", money(net_2022)),
    sprintf("The same signal lost %s, with a Sharpe ratio of %s", money(-held$net_pnl), plain(held$sharpe))
  )
  check <- function(lines) check_readme(lines, list(), facts, c("2021 to 2024", "the usual bar is 0.95", "2025 was opened once"), "Result")
  notes <- release_notes()
  expect_equal(check(notes), character(0))
  # the other years together lost money
  expect_lt(load$net_pnl - net_2022, 0)
  # a sign that got lost is caught
  expect_match(check(sub("ratio of -0.08", "ratio of 0.08", notes, fixed = TRUE)), "0.08", all = FALSE, fixed = TRUE)
})

test_that("ci runs the setup steps of the readme", {
  lines <- readLines(repo_path("README.md"), encoding = "UTF-8")
  how <- lines[section_rows(lines, "How to run")]
  workflow <- trimws(readLines(repo_path(".github", "workflows", "ci.yml")))
  clone <- match("git clone https://github.com/SameerIndrayan/dart-walkforward.git", how)
  restore <- match("Rscript -e 'renv::restore()'", how)
  tests <- match("Rscript tests/testthat.R", how)
  sample <- match("DART_CONFIG=config-extract.yml Rscript -e 'targets::tar_make()'", how)
  # clone first then packages then tests then the sample
  expect_false(is.unsorted(c(clone, restore, tests, sample), na.rm = FALSE))
  expect_true("- uses: r-lib/actions/setup-renv@v2" %in% workflow)
  expect_true("- name: Run tests" %in% workflow)
  expect_true("run: Rscript tests/testthat.R" %in% workflow)
  expect_true("DART_CONFIG: config-extract.yml" %in% workflow)
  expect_true("Rscript -e 'targets::tar_make()'" %in% workflow)
  # the r version in both
  expect_match(how, "R 4.5", all = FALSE, fixed = TRUE)
  expect_match(workflow, "r-version: \"4.5.", all = FALSE, fixed = TRUE)
})
