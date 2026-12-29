check_prices <- function(prices, zones) {
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  # walk first to last day so a day missing from both feeds still counts
  days <- seq(min(prices$delivery_date), max(prices$delivery_date), by = "day")
  grid <- hour_grid(days)[, .(delivery_date, hour_local, occurrence)]
  expected <- grid[, .(zone = zones), by = .(delivery_date, hour_local, occurrence)]
  data.table::data.table(
    check = c("missing_zone_hours", "unexpected_zone_hours", "duplicate_zone_hours", "missing_prices"),
    failures = c(
      nrow(expected[!prices, on = key]),
      nrow(prices[!expected, on = key]),
      sum(duplicated(prices, by = key)),
      sum(!is.finite(prices$dam) | !is.finite(prices$rt))
    )
  )
}

require_quality <- function(prices, zones) {
  if (nrow(prices) == 0) stop("no price rows loaded")
  report <- check_prices(prices, zones)
  bad <- report[failures > 0]
  # stop the whole run since a bad join here would look like a trading signal
  if (nrow(bad) > 0) {
    stop("price quality failed: ", paste(bad$check, bad$failures, collapse = ", "))
  }
  prices
}
