library(data.table)

repo_path <- function(...) testthat::test_path("..", "..", ...)

for (f in list.files(repo_path("R"), full.names = TRUE)) source(f)

# made up flat prices used only in tests
flat_prices <- function(first, days, zones = "WEST", dam = 30, rt = 30) {
  grid <- hour_grid(as.Date(first) + seq_len(days) - 1L)
  out <- grid[, .(zone = zones), by = .(delivery_date, hour_local, occurrence)]
  out[, `:=`(dam = dam, rt = rt)][]
}

signals_for <- function(prices, lookback = 3, min_days = 2) {
  settings <- list(lookback_days = lookback, min_days = min_days)
  build_signal_table(prices, settings, 5, repo_path("sql", "lagged_dart.sql"))
}

last_week_for <- function(prices, days_back = 7) {
  build_signal_table(prices, list(days_back = days_back), 5, repo_path("sql", "same_hour_last_week.sql"))
}

# loads go straight on the price rows as if the bid join had already run
change_for <- function(rows, days_back = 7) {
  build_signal_table(rows, list(days_back = days_back), 5, repo_path("sql", "forecast_change.sql"))
}

bid_forecasts_for <- function(bids, forecasts) {
  join_bid_forecasts(bids, forecasts, 5, repo_path("sql", "bid_forecast.sql"))
}

# one bid per real hour and zone
bid_table <- function(days, zones = "WEST") {
  hour_grid(as.Date(days))[, .(zone = zones), by = .(delivery_date, hour_local, occurrence)]
}

# made up forecast versions one per day each running six days
forecast_table <- function(first, versions, zones = "WEST", load = 1000) {
  rbindlist(lapply(as.Date(first) + seq_len(versions) - 1L, function(day) {
    day <- as.Date(day, origin = "1970-01-01")
    out <- hour_grid(day + 0:5)[, .(zone = zones), by = .(delivery_date, hour_local, occurrence)]
    # saved at 7:30 the morning before like a normal file
    saved <- as.POSIXct(paste(day - 1L, "07:30:00"), tz = market_tz)
    data.table(first_day = day, saved_at = saved, out, load_mw = load)
  }))
}

sample_prices <- function() read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))

# wreck everything from the day before delivery onward since none of it is out at 5 am
wreck_late_prices <- function(prices, day) {
  copy(prices)[delivery_date >= day - 1L, `:=`(dam = dam + 500, rt = rt - 900)]
}

# march 12 has the 23 hour day in its history and the 17th has it exactly a week back
leakage_days <- as.Date(c("2024-03-12", "2024-03-17", "2024-03-20", "2024-03-31"))

# the settings the sample run uses
sample_specs <- function() declared_signals(read_config(repo_path("config-extract.yml"))$signals)

sample_forecasts <- function() read_forecast_extract(repo_path("data", "extract", "forecasts_2024-03-01_2024-03-31.csv"))

volatility_for <- function(prices, lookback = 3, min_days = 2, sql_path = repo_path("sql", "volatility.sql")) {
  build_volatility(prices, list(lookback_days = lookback, min_days = min_days), 5, sql_path)
}

ny_time <- function(text) as.POSIXct(text, tz = market_tz)

# two made up ledger rows with three hours each unless other letters are given
toy_positions <- function(day, positions = c("S.B", "..."), strategy = "toy") {
  data.table(
    delivery_date = as.Date(day), strategy = strategy, zone = c("WEST", "NORTH"), position_mw = "1",
    positions = positions, threshold = "2", cutoff = "none", settings_hash = "abc"
  )
}
