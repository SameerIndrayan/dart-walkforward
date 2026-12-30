test_that("the windows go on from the research run and keep their 30 days", {
  cfg <- read_config(repo_path("config.yml"))
  folds <- holdout_folds(cfg, "2025-01-01", "2025-12-31")
  # 2 july 2021 plus 42 times 30 days is 13 december 2024
  expect_equal(folds$fold, 43:55)
  expect_equal(folds$test_start[1:2], as.Date(c("2024-12-13", "2025-01-12")))
  expect_equal(folds$test_end[13], as.Date("2025-12-31"))
  # 180 days that stop two days before the first test day
  expect_equal(c(folds$train_start[1], folds$train_end[1]), as.Date(c("2024-06-14", "2024-12-10")))
})

test_that("no 2025 file is asked for before the unlock", {
  cfg <- read_config(repo_path("config.yml"))
  asked <- character()
  download <- function(feed, month, dir) {
    asked <<- c(asked, paste(dir, month))
    stop("got this far")
  }
  path <- file.path(withr::local_tempdir(), "unlock.csv")
  fetch <- function(cfg) fetch_holdout(cfg, "2025-01-01", "2025-12-31", path, "raw", "held", download)
  expect_error(fetch(cfg), "still closed")
  unlock_holdout(cfg, path, "freeze", ny_time("2026-06-01 12:00:00"), function(tag, path) "abc123")
  other <- cfg
  other$signals$lagged_dart$lookback_days <- 14
  expect_error(fetch(other), "refused")
  expect_length(asked, 0)
  # 14 june less 28 days of history and 3 more is 14 may
  expect_error(fetch(cfg), "got this far")
  expect_equal(asked, "raw 2024-05-01")
})

test_that("a last day that is in no file stops the holdout and is not scored as flat", {
  cfg <- read_config(repo_path("config-extract.yml"))
  withr::local_dir(withr::local_tempdir())
  dir.create(file.path("data", "raw"), recursive = TRUE)
  write_month("2024-03-01")
  write_forecast_month("2024-03-01")
  cfg$data$zones <- "WEST"
  download <- function(feed, month, dir) file.path(dir, feed_file_name(feed, month))
  # training for the 27th starts on the 11th and ten days before that is the 1st
  fetch <- function() fetch_holdout(cfg, as.Date("2024-03-27"), as.Date("2024-03-31"), "none", download = download)
  # 31 days with one hour less on the 10th
  expect_equal(nrow(fetch()$prices), 31 * 24 - 1)
  write_month("2024-03-01", drop = "2024-03-31")
  expect_error(fetch(), "missing_zone_hours 24")
  write_month("2024-03-01")
  write_forecast_month("2024-03-01", drop = "2024-03-31")
  expect_error(fetch(), "missing_versions 1")
})

sample_run <- function(prices = sample_prices(), forecasts = sample_forecasts()) {
  cfg <- read_config(repo_path("config-extract.yml"))
  folds <- holdout_folds(cfg, "2024-03-22", "2024-03-31")
  run_frozen(prices, forecasts, cfg, folds, repo_path("sql"))$positions
}

test_that("the frozen run holds what the ledger code would have written that day", {
  positions <- sample_run()
  cfg <- read_config(repo_path("config-extract.yml"))
  for (day in as.Date(c("2024-03-24", "2024-03-31"))) {
    day <- as.Date(day, origin = "1970-01-01")
    live <- live_positions(sample_prices(), sample_forecasts(), cfg, day, repo_path("sql"))
    own <- positions[delivery_date == day][order(hour_local, occurrence), .(letters = position_letters(position_mw)), by = .(strategy, zone)]
    both <- merge(live, own, by = c("strategy", "zone"))
    expect_equal(nrow(both), 16)
    expect_equal(both$positions, both$letters)
  }
  expect_true(any(positions$position_mw != 0))
})

test_that("prices after the deadline cannot change a frozen position", {
  day <- as.Date("2024-03-24")
  clean <- sample_run()[delivery_date == day]
  # the ones it is scored on are changed too so only positions are compared
  wrecked <- sample_run(wreck_late_prices(sample_prices(), day))[delivery_date == day]
  expect_equal(wrecked$position_mw, clean$position_mw)
})

test_that("a day without real time prices is a day with no trades", {
  prices <- sample_prices()
  prices[delivery_date == as.Date("2024-03-28") & hour_local == 3 & zone == "WEST", rt := NA]
  expect_equal(realtime_gaps(prices), as.Date("2024-03-28"))
  cfg <- read_config(repo_path("config-extract.yml"))
  # one missing hour blanks the whole day in both zones
  prices <- check_live_prices(prices, cfg$data$zones, realtime_gaps(prices), month_days("2024-03-01", "2024-03-01"))
  scored <- score_frozen(sample_run(prices), cfg, "2024-03-25", "2024-03-31")
  expect_equal(unique(scored$summary$days), 7)
  sell <- scored$daily[strategy == "always_sell"]
  # 24 hours in two zones
  expect_equal(sell$mwh, c(48, 48, 48, 0, 48, 48, 48))
  expect_equal(sell$pnl[4], 0)
  # worked out straight from the prices
  want <- sample_prices()[delivery_date == as.Date("2024-03-30"), sum(dam - rt) - 48 * 0.3833]
  expect_equal(sell$pnl[6], want)
})

test_that("the verdict only looks at the signal named before the run", {
  s <- data.table(strategy = c("a", "b", "c", "d"), net_pnl = c(5, 5, -1, 0), sharpe_low = c(0.1, -0.1, -2, NA))
  expect_equal(vapply(s$strategy, function(x) holdout_verdict(s, x), ""), c(a = "held up", b = "inconclusive", c = "failed", d = "failed"))
  expect_error(holdout_verdict(s, "e"), "no result")
})

test_that("a day that differs from the research run is named", {
  positions <- data.table(strategy = "a", delivery_date = as.Date("2024-12-30") + 0:1, dam = 30, rt = c(20, 35), position_mw = c(1, -1))
  # 10 less 0.50 and 5 less 0.50 and the third day is only in one of them
  research <- data.table(strategy = "a", delivery_date = as.Date("2024-12-29") + 0:2, pnl = c(1, 9.5, 4.5), mwh = 1)
  expect_equal(check_against_research(positions, research, 0.5), 2)
  expect_error(check_against_research(positions, research[3, pnl := 4.4], 0.5), "on 1 rows, first a on 2024-12-31")
})

test_that("the first result is never overwritten", {
  path <- file.path(withr::local_tempdir(), "out.csv")
  table <- data.table(day = as.Date("2025-01-01") + 0:1, pnl = c(1.25, NA))
  write_once(table, path)
  before <- readLines(path)
  write_once(copy(table), path)
  expect_error(write_once(copy(table)[1, pnl := 1.26], path), "first result stays")
  expect_error(write_once(table[1], path), "first result stays")
  expect_identical(readLines(path), before)
})
