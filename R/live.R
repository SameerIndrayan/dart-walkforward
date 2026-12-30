# how many days back any signal or the filter can look
longest_look <- function(cfg) {
  max(unlist(lapply(c(cfg$signals, list(cfg$volatility_filter)), function(s) s[c("lookback_days", "days_back")])))
}

# the training and test window tomorrow falls in with the 30 day blocks still counted from the study
live_window <- function(cfg, delivery_date) {
  w <- cfg$walkforward
  folds <- make_folds(cfg$data$first_month, delivery_date, w$train_days, w$test_days, w$embargo_days)
  fold <- folds[.N]
  # a window of n days for day d starts at d minus n minus 1
  list(fold = fold, history_start = fold$train_start - longest_look(cfg) - 1L)
}

# the only months the ledger may download
live_months <- function(first_day, last_day, first_allowed, now) {
  month_of <- function(day) as.Date(format(as.Date(day), "%Y-%m-01"))
  months <- month_sequence(month_of(first_day), month_of(last_day))
  # keeps the 2025 holdout closed
  if (min(months) < as.Date(first_allowed)) stop("the ledger may not load months before ", first_allowed)
  if (max(months) > as.Date(format(now, "%Y-%m-%d", tz = market_tz))) stop("that month has not started")
  months
}

# a file saved while its month was still running has to be fetched again
month_is_settled <- function(path, month) {
  next_month <- seq(as.Date(month), by = "month", length.out = 2)[2]
  # two days of slack for late files
  is_valid_zip(path) && file.mtime(path) >= as.POSIXct(paste(next_month + 2L, "00:00:00"), tz = market_tz)
}

download_live_months <- function(feed, months, live_dir, refresh = FALSE) {
  vapply(as.character(months), function(month) {
    settled <- month_is_settled(file.path(live_dir, feed_file_name(feed, month)), month)
    download_month(feed, month, live_dir, refresh = refresh || !settled)
  }, character(1), USE.NAMES = FALSE)
}

# first and last day of each gap written out as single days
gap_days <- function(ranges) {
  days <- lapply(ranges, function(r) seq(as.Date(r[[1]]), as.Date(r[[2]]), by = "day"))
  do.call(c, c(list(as.Date(character())), days))
}

# strict on every day except the ones the config says nyiso never posted
check_live_prices <- function(prices, zones, gaps) {
  prices <- data.table::copy(prices)
  # any number will do here since it is taken out again below
  prices[delivery_date %in% gaps, rt := 0]
  require_quality(prices, zones)
  prices[delivery_date %in% gaps, rt := NA_real_][]
}

# checked prices up to the day before yesterday and every forecast up to now
fetch_live <- function(cfg, delivery_date, now, live_dir = "data/live", download = download_live_months) {
  start <- live_window(cfg, delivery_date)$history_start
  # d minus 2 is the last full day of real time prices
  known <- delivery_date - 2L
  price_months <- live_months(start, known, cfg$ledger$first_month, now)
  # the forecast in time for tomorrow is in the file named for today
  forecast_months <- live_months(start, delivery_date - 1L, cfg$ledger$first_month, now)
  zones <- cfg$data$zones
  prices <- data.table::rbindlist(Map(
    read_price_month, download("dam", price_months, live_dir), download("rt", price_months, live_dir),
    MoreArgs = list(zones = zones)
  ))
  # today is half done in the real time file so it goes before the check
  prices <- check_live_prices(prices[delivery_date >= start & delivery_date <= known], zones, gap_days(cfg$ledger$no_realtime))
  if (min(prices$delivery_date) != start || max(prices$delivery_date) != known) {
    stop("prices do not run from ", start, " to ", known, " yet")
  }
  forecasts <- data.table::rbindlist(lapply(download("forecast", forecast_months, live_dir), read_forecast_zip, zones = zones))
  list(prices = prices, forecasts = require_forecast_quality(forecasts, zones))
}
