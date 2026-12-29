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
  build_signal_table(prices, lookback, min_days, 5, repo_path("sql", "lagged_dart.sql"))
}
