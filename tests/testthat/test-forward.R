sample_cfg <- function() read_config(repo_path("config-extract.yml"))

live_for <- function(day, prices = sample_prices(), forecasts = sample_forecasts(), cfg = sample_cfg()) {
  live_positions(prices, forecasts, cfg, as.Date(day), repo_path("sql"))
}

# the whole sample run the way the pipeline does it
sample_books <- function() {
  cfg <- sample_cfg()
  prices <- sample_prices()
  w <- cfg$walkforward
  folds <- make_folds(min(prices$delivery_date), max(prices$delivery_date), w$train_days, w$test_days, w$embargo_days)
  loads <- bid_forecasts_for(prices[, .(delivery_date, hour_local, occurrence, zone)], sample_forecasts())
  volatility <- volatility_for(prices, cfg$volatility_filter$lookback_days, cfg$volatility_filter$min_days)
  size <- cfg$execution$position_mw
  cost <- cfg$execution$cost_per_mwh
  rbindlist(lapply(declared_signals(cfg$signals), function(spec) {
    table <- build_signal(spec, signal_input(spec, prices, loads), 5, repo_path(spec$sql))
    table <- fit_signal(spec, table, folds)$table
    run <- backtest_signal(table, folds, w$thresholds, size, cost)
    filtered <- filter_signal(table, volatility, run, folds, cfg$volatility_filter$cutoff_quantiles, size, cost)
    rbind(run$positions, filtered$positions, fill = TRUE)
  }), fill = TRUE)
}

test_that("one letter per hour says which side was taken", {
  # sell twice then nothing then buy
  expect_equal(position_letters(c(1, 1, 0, -1)), "SS.B")
  expect_equal(position_letters(c(-0.5, 0.5)), "BS")
})

test_that("tomorrow gets the positions the backtest gives that day", {
  books <- sample_books()
  prices <- sample_prices()
  for (day in c("2024-03-18", "2024-03-24", "2024-03-29", "2024-03-31")) {
    day <- as.Date(day)
    # only the history a live run would download
    start <- live_window(sample_cfg(), day)$history_start
    live <- live_for(day, prices[delivery_date >= start & delivery_date <= day - 2L])
    want <- books[delivery_date == day][order(hour_local, occurrence)]
    want <- want[, .(letters = position_letters(position_mw), band = number_text(threshold[1])), by = .(strategy, zone)]
    # four signals with and without the filter in two zones
    expect_equal(nrow(live), 4 * 2 * 2)
    both <- merge(live, want, by = c("strategy", "zone"))
    expect_equal(nrow(both), nrow(live))
    expect_equal(both$positions, both$letters)
    expect_equal(both$threshold, both$band)
  }
  # the comparison would be empty if nothing ever traded
  expect_gt(books[delivery_date >= as.Date("2024-03-18"), sum(position_mw != 0)], 0)
})

test_that("nothing published after the deadline can change tomorrow", {
  day <- as.Date("2024-03-29")
  clean <- live_for(day)
  expect_true(any(grepl("[SB]", clean$positions)))
  late <- copy(sample_forecasts())[saved_at > bid_deadline(day), load_mw := load_mw * 3]
  expect_equal(live_for(day, wreck_late_prices(sample_prices(), day), late), clean)
  # an older price does matter
  moved <- copy(sample_prices())[delivery_date == day - 7L, rt := rt + 200]
  expect_false(identical(live_for(day, moved)$positions, clean$positions))
})

test_that("it stops when the newest full day is not there", {
  prices <- sample_prices()[delivery_date <= as.Date("2024-03-26")]
  expect_error(live_for("2024-03-29", prices), "prices for 2024-03-27 are not there yet")
})

test_that("a past day without prices is left out and does not stop all trading", {
  prices <- copy(sample_prices())[delivery_date == as.Date("2024-03-16"), rt := NA]
  out <- live_for("2024-03-29", prices)
  expect_false(anyNA(out$positions))
  expect_true(any(grepl("[SB]", out$positions)))
})

test_that("a clock change day has a letter for every real hour", {
  # real time moves a little since a model cannot be fitted to a flat line
  uneven <- function(first, days) flat_prices(first, days)[, rt := 28 + (hour_local + mday(delivery_date)) %% 5]
  cfg <- sample_cfg()
  cfg$data$first_month <- "2024-10-01"
  cfg$data$zones <- "WEST"
  forecasts <- forecast_table("2024-10-01", 34)
  out <- live_for("2024-11-03", uneven("2024-10-01", 32), forecasts, cfg)
  expect_equal(nchar(out$positions), rep(25, 8))
  cfg$data$first_month <- "2024-02-01"
  out <- live_for("2024-03-10", uneven("2024-02-01", 37), forecast_table("2024-02-01", 39), cfg)
  expect_equal(nchar(out$positions), rep(23, 8))
})

test_that("running twice writes tomorrow once and the second run downloads nothing", {
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  at <- function(text) function() as.POSIXct(text, tz = market_tz)
  from_sample <- function(cfg, day, now) list(prices = sample_prices(), forecasts = sample_forecasts())
  no_fetch <- function(...) stop("downloaded something")
  run <- function(time, fetch) run_ledger(sample_cfg(), path, at(time), fetch, repo_path("sql"))
  first <- run("2024-03-28 01:15:00", from_sample)
  expect_equal(first, list(day = as.Date("2024-03-29"), added = 16L))
  before <- readLines(path)
  expect_equal(run("2024-03-28 02:15:00", no_fetch)$added, 0)
  # also after bids closed since the day is already there
  expect_equal(run("2024-03-28 09:00:00", no_fetch)$added, 0)
  expect_identical(readLines(path), before)
  # the next night adds one more day under the first
  expect_equal(run("2024-03-29 01:15:00", from_sample)$added, 16)
  expect_equal(ledger_problems(path), character())
  # too late for the day after and nothing is fetched or written
  expect_error(run("2024-03-30 05:00:00", no_fetch), "closed")
  expect_length(readLines(path), 1 + 32)
  # same setup on both days means the same code and each strategy has its own
  log <- read_ledger(path)
  expect_equal(uniqueN(log$settings_hash), 8)
})

test_that("a download that ends after bids close writes nothing", {
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  times <- c("2024-03-28 04:59:50", "2024-03-28 05:00:10")
  calls <- 0
  slow_clock <- function() {
    calls <<- calls + 1
    as.POSIXct(times[calls], tz = market_tz)
  }
  from_sample <- function(cfg, day, now) list(prices = sample_prices(), forecasts = sample_forecasts())
  expect_error(run_ledger(sample_cfg(), path, slow_clock, from_sample, repo_path("sql")), "closed")
  expect_false(file.exists(path))
})
