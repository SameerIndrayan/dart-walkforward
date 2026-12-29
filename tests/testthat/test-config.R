test_that("both shipped configs load and add up the cost", {
  for (name in c("config.yml", "config-extract.yml")) {
    cfg <- read_config(repo_path(name))
    # 0.1333 fee plus 0.25 slippage
    expect_equal(cfg$execution$cost_per_mwh, 0.3833)
    expect_true(is.infinite(max(cfg$walkforward$thresholds)))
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
