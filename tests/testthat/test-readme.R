small_readme <- function() {
  c(
    "# demo", "", "It ran 9 times.", "", "## Results", "",
    "<!-- table: results -->", "| Strategy | Net P&L | Sharpe |", "|---|---|---|", "| A | -$1,200 | -0.45 |", "| B | $30 | 1.34 |", "",
    "B made $30 with a Sharpe of 1.34,", "and A lost $1,200. See [run 7](docs/7.md) and `file_8.csv`.", "", "## Limitations", "", "Only 2 rows."
  )
}

small_table <- function() list(results = rbind(c("A", "-$1,200", "-0.45"), c("B", "$30", "1.34")))

small_facts <- function() c("B made $30 with a Sharpe of 1.34", "A lost $1,200")

check_small <- function(lines = small_readme(), facts = small_facts(), tables = small_table()) {
  # the 7 is only a name
  check_readme(lines, tables, facts, "run 7")
}

test_that("numbers are written the way the readme writes them", {
  expect_equal(money(c(-44045.09, 392697.4445, 0)), c("-$44,045", "$392,697", "$0"))
  expect_equal(money(c(-0.378, 2.466), 2), c("-$0.38", "$2.47"))
  # a tiny loss is not minus zero
  expect_equal(money(-0.2), "$0")
  expect_equal(plain(c(-0.004, 1279.4, 1.335179)), c("0.00", "1,279.40", "1.34"))
  expect_equal(percent(0.28174), "28%")
  expect_equal(percent(-0.00773, 2), "-0.77%")
  expect_equal(chance(c(1.8e-5, 0.0700, 0.99999)), c("<0.001", "0.070", ">0.999"))
  expect_equal(long_date(as.Date("2021-07-02")), "2 July 2021")
})

test_that("a readme that agrees with the files has no problems", {
  expect_length(check_small(), 0)
})

test_that("one wrong cell is named with both values", {
  lines <- sub("| 1.34 |", "| 1.43 |", small_readme(), fixed = TRUE)
  expect_equal(check_small(lines), "table results, B, Sharpe: readme says 1.43 and the files say 1.34")
})

test_that("a missing row or table is a problem", {
  # the failed strategy left out
  expect_match(check_small(small_readme()[-10]), "readme has 1 rows and the files have 2", all = FALSE)
  expect_match(check_small(small_readme()[-7]), "table results: not found", all = FALSE)
})

test_that("a wrong number in a sentence is shown next to the right one", {
  lines <- sub("A lost $1,200", "A lost $1,100", small_readme(), fixed = TRUE)
  out <- check_small(lines)
  expect_equal(out[1], "readme says \"A lost $1,100\" and the files say \"A lost $1,200\"")
  # and the old number is now one that nothing backs up
  expect_match(out[2], "nothing checks.*1,100")
  expect_match(check_small(facts = c(small_facts(), "C made $5")), "no such sentence", all = FALSE)
})

test_that("a sentence only counts with the whole number and its sign", {
  expect_true(grepl(exactly("1.34"), "a Sharpe of 1.34.", perl = TRUE))
  for (other in c("-1.34", "11.34", "1.345", "1.34%", "$1.34")) expect_false(grepl(exactly("1.34"), other, perl = TRUE))
})

test_that("a new number in the results needs a check", {
  lines <- append(small_readme(), "It won on 61% of days.", after = 14)
  expect_match(check_small(lines), "nothing checks.*61%")
  # other sections are left alone
  expect_length(check_small(c(small_readme(), "61% more.")), 0)
})

# two signals with two setups and one of each pair lost money
small_log <- function() {
  data.table(
    config_hash = c("a", "b", "c", "d"), signal = rep(c("up", "down"), each = 2),
    threshold = rep(c("0", "picked"), 2), cutoff = "none",
    test_net_pnl = c(10, -2000.4, -3, 0), test_sharpe = c(0.5, -1.234, -0.1, 0)
  )
}

test_that("the table of tries has every setup also the ones that lost", {
  out <- trial_grid(small_log())
  expect_equal(names(out), c("setup", "up", "down"))
  expect_equal(as.character(out$setup), c("Fixed threshold 0", "Threshold picked in training"))
  expect_equal(out$up, c("$10 (0.50)", "-$2,000 (-1.23)"))
  expect_equal(out$down, c("-$3 (-0.10)", "$0 (0.00)"))
  # a corrected rerun under the same hash replaces the old cell
  fixed <- rbind(small_log(), small_log()[1][, test_net_pnl := 11])
  expect_equal(trial_grid(fixed)$up[1], "$11 (0.50)")
  expect_error(trial_grid(small_log()[-4]), "missing one of the setups")
  expect_error(trial_grid(rbind(small_log(), small_log()[1][, config_hash := "e"])), "several settings")
})

real_results <- function() read_results(repo_path("results"), repo_path("data", "trial_log.csv"))

test_that("the real readme agrees with the committed results", {
  results <- real_results()
  tables <- readme_tables(results)
  problems <- check_readme(readLines(repo_path("README.md"), encoding = "UTF-8"), tables, readme_facts(results), readme_settings())
  expect_equal(problems, character(0))
  claims <- readme_claims(results)
  expect_equal(names(claims)[!claims], character(0))
  # four signals with ten setups each
  expect_equal(dim(tables$trials), c(10, 5))
  # every declared signal without and with the filter plus two baselines
  expect_equal(nrow(tables$results), 2 * length(signal_registry()) + 2)
})

real_holdout <- function() read_holdout(repo_path("data", "holdout_unlock.csv"), repo_path("results"))

test_that("no sentence is lost or written twice", {
  # the readme check cannot miss a sentence that is no longer asked for outside the results
  facts <- readme_facts(real_results())
  expect_length(facts, 78)
  expect_equal(anyDuplicated(facts), 0)
  expect_false(anyNA(facts))
  expect_null(names(facts))
  expect_length(learned_facts(real_results(), real_holdout(), "forecast_change"), 5)
})

test_that("the holdout section agrees with the one run on 2025", {
  held <- real_holdout()
  results <- real_results()
  lines <- readLines(repo_path("README.md"), encoding = "UTF-8")
  check <- function(held) {
    check_readme(lines, holdout_readme_tables(held, results$summary), holdout_facts(held, results, "forecast_change"), holdout_settings(), "2025 holdout")
  }
  expect_equal(check(held), character(0))
  claims <- holdout_claims(held, "forecast_change")
  expect_equal(names(claims)[!claims], character(0))
  # a nicer number in the file would not match the text any more
  held$summary[strategy == "forecast_change", net_pnl := 2976.35]
  expect_match(check(held), "Load forecast change, Net P&L: readme says -\\$2,976 and the files say \\$2,976", all = FALSE)
})

test_that("what i learned quotes the same numbers as both runs", {
  held <- real_holdout()
  lines <- readLines(repo_path("README.md"), encoding = "UTF-8")
  check <- function(lines) {
    check_readme(lines, list(), learned_facts(real_results(), held, "forecast_change"), learned_settings(), "What I learned")
  }
  expect_equal(check(lines), character(0))
  # a number nobody worked out is caught here too
  at <- match("## What I learned", lines)
  expect_match(check(append(lines, "It won 61% of the time.", after = at)), "nothing checks.*61%", all = FALSE)
})

test_that("results from another run do not pass", {
  results <- real_results()
  # one dollar more on one day
  results$daily[1, pnl := pnl + 1]
  expect_false(readme_claims(results)[["daily profits add up to the summary"]])
  results$log[signal == "ridge" & threshold == "picked" & cutoff == "none", test_net_pnl := 0]
  expect_false(readme_claims(results)[["the summary has the profits in the trial log"]])
})

test_that("the script fails when a number differs", {
  script <- normalizePath(repo_path("scripts", "check_readme.R"))
  dir <- withr::local_tempdir()
  file.copy(repo_path(c("R", "results", "README.md", "config.yml")), dir, recursive = TRUE)
  dir.create(file.path(dir, "data"))
  file.copy(repo_path("data", c("trial_log.csv", "holdout_unlock.csv")), file.path(dir, "data"))
  # the child has no project profile in here so hand it the packages
  withr::local_envvar(R_LIBS = paste(.libPaths(), collapse = .Platform$path.sep))
  withr::local_dir(dir)
  run <- function() suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), shQuote(script), stdout = TRUE, stderr = TRUE))
  good <- run()
  expect_null(attr(good, "status"))
  expect_match(good, "matches the results", all = FALSE)
  lines <- readLines("README.md", encoding = "UTF-8")
  writeLines(sub("$392,697 | $2.47 | 1.34", "$392,697 | $2.47 | 1.43", lines, fixed = TRUE), "README.md", useBytes = TRUE)
  bad <- run()
  expect_equal(attr(bad, "status"), 1)
  expect_match(bad, "Load forecast change, Sharpe: readme says 1.43 and the files say 1.34", all = FALSE, fixed = TRUE)
})
