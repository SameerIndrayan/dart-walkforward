test_that("both shipped configs load and add up the cost", {
  for (name in c("config.yml", "config-extract.yml")) {
    cfg <- read_config(repo_path(name))
    # 0.1333 fee plus 0.25 slippage
    expect_equal(cfg$execution$cost_per_mwh, 0.3833)
    expect_true(is.infinite(max(cfg$walkforward$thresholds)))
    # the filter measures the same days as the lagged dart signal
    window <- c("lookback_days", "min_days")
    expect_equal(cfg$volatility_filter[window], cfg$signals$lagged_dart[window])
    # every registered signal is declared with its settings
    expect_equal(names(declared_signals(cfg$signals)), names(signal_registry()))
  }
})

test_that("a range that reaches the holdout is refused", {
  text <- readLines(repo_path("config.yml"))
  text <- sub("last_month: 2024-12-01", "last_month: 2025-01-01", text)
  f <- withr::local_tempfile(lines = text, fileext = ".yml")
  expect_error(read_config(f), "holdout")
})

test_that("bootstrap settings that make no sense are refused", {
  text <- readLines(repo_path("config.yml"))
  with_line <- function(old, new) {
    withr::local_tempfile(lines = sub(old, new, text), fileext = ".yml", .local_envir = parent.frame())
  }
  expect_error(read_config(with_line("block_days: 14", "block_days: 0")), "at least one day")
  expect_error(read_config(with_line("level: 0.95", "level: 95")), "between 0 and 1")
})

test_that("blocks that cannot be split in half are refused", {
  text <- readLines(repo_path("config.yml"))
  with_blocks <- function(line) {
    withr::local_tempfile(lines = sub("blocks: 16", line, text), fileext = ".yml", .local_envir = parent.frame())
  }
  expect_equal(read_config(with_blocks("blocks: 8"))$overfit$blocks, 8)
  expect_error(read_config(with_blocks("blocks: 15")), "even number")
  expect_error(read_config(with_blocks("blocks: 0")), "even number")
  expect_error(read_config(with_blocks("other: 16")), "even number")
})

test_that("the filter choices have to include no filter", {
  text <- readLines(repo_path("config.yml"))
  with_choices <- function(choices) {
    withr::local_tempfile(lines = sub("[0.5, 0.75, 0.9, 1]", choices, text, fixed = TRUE), fileext = ".yml", .local_envir = parent.frame())
  }
  expect_equal(read_config(with_choices("[0.5, 1]"))$volatility_filter$cutoff_quantiles, c(0.5, 1))
  expect_error(read_config(with_choices("[0.5, 0.9]")), "must include 1")
  expect_error(read_config(with_choices("[0, 1]")), "above 0")
  expect_error(read_config(with_choices("[0.5, 0.5, 1]")), "different")
})

test_that("a cost sweep that cannot be stepped through is refused", {
  text <- readLines(repo_path("config.yml"))
  with_step <- function(line) {
    withr::local_tempfile(lines = sub("step_per_mwh: 0.05", line, text), fileext = ".yml", .local_envir = parent.frame())
  }
  expect_equal(read_config(with_step("step_per_mwh: 0.5"))$cost_sweep$step_per_mwh, 0.5)
  expect_error(read_config(with_step("step_per_mwh: 0")), "above 0")
  expect_error(read_config(with_step("step_per_mwh: 5")), "no more than the max")
  expect_error(read_config(with_step("other: 0.05")), "needs max_per_mwh")
})

test_that("the holdout needs a signal that exists and an end after its start", {
  text <- readLines(repo_path("config.yml"))
  with_line <- function(old, new) {
    withr::local_tempfile(lines = sub(old, new, text), fileext = ".yml", .local_envir = parent.frame())
  }
  expect_error(read_config(with_line("primary: forecast_change", "primary: forecast")), "one of the signals")
  expect_error(read_config(with_line("last_day: 2025-12-31", "last_day: 2024-12-31")), "before the holdout starts")
})
