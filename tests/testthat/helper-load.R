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

# made up monthly zips in data/raw and drop leaves whole days out of them
write_month <- function(month, dam = 31, drop = character()) {
  first <- as.Date(month)
  days <- as.integer(seq(first, by = "month", length.out = 2)[2] - first)
  # real time cycles 28 29 30 so dart is 3 2 1 and never flat
  prices <- flat_prices(first, days, dam = dam)[, rt := 28 + as.integer(delivery_date) %% 3]
  prices <- prices[!delivery_date %in% as.Date(drop)]
  write_feed("dam", month, prices, prices$dam)
  write_feed("rt", month, prices, prices$rt)
}

write_feed <- function(feed, month, prices, price) {
  stamp <- sprintf("%s %02d:00", format(prices$delivery_date, "%m/%d/%Y"), prices$hour_local)
  csv <- file.path(withr::local_tempdir(), paste0(feed, ".csv"))
  writeLines(c(paste(lbmp_header, collapse = ","), sprintf("%s,WEST,61752,%.2f,0.00,0.00", stamp, price)), csv)
  zip_path <- file.path("data", "raw", feed_file_name(feed, month))
  # zip adds to an old archive so start clean
  unlink(zip_path)
  utils::zip(zip_path, csv, flags = "-jq")
}

write_forecast_month <- function(month, load = 1000, drop = character()) {
  # the zip clock follows the session so pin it to new york
  withr::local_timezone(market_tz)
  first <- as.Date(month)
  days <- seq(first, seq(first, by = "month", length.out = 2)[2] - 1, by = "day")
  rows <- forecast_table(first, length(days), load = load)
  rows[, line := sprintf(
    "%s %02d:00,1,1,1,1,1,1,1,1,1,1,%d,1", format(delivery_date, "%m/%d/%Y"), hour_local, as.integer(load_mw)
  )]
  days <- days[!days %in% as.Date(drop)]
  dir <- withr::local_tempdir()
  files <- file.path(dir, format(days, "%Y%m%disolf.csv"))
  for (i in seq_along(days)) {
    writeLines(c(paste(forecast_header, collapse = ","), rows[first_day == days[i], line]), files[i])
    Sys.setFileTime(files[i], rows[first_day == days[i], saved_at][1])
  }
  zip_path <- file.path("data", "raw", feed_file_name("forecast", month))
  unlink(zip_path)
  utils::zip(zip_path, files, flags = "-jqX")
}
