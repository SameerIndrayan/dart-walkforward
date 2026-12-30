# first to last day of a table with no holes
day_span <- function(days) seq(min(days), max(days), by = "day")

check_prices <- function(prices, zones, days = day_span(prices$delivery_date)) {
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  # the default cannot see a hole at either end so a real run has to say which days it wants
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

stop_on_failures <- function(report, what, days) {
  bad <- report[failures > 0]
  # stop the whole run since a bad join here would look like a trading signal
  if (nrow(bad) > 0) {
    stop(what, " quality failed: ", paste(bad$check, bad$failures, collapse = ", "), " (expected ", min(days), " to ", max(days), ")")
  }
}

# no default for the days or a cut off file would set its own range
require_quality <- function(prices, zones, days) {
  if (nrow(prices) == 0) stop("no price rows loaded")
  stop_on_failures(check_prices(prices, zones, days), "price", days)
  prices
}

check_forecasts <- function(forecasts, zones, days = forecast_days, file_days = day_span(forecasts$first_day)) {
  version_key <- c("first_day", "delivery_date", "hour_local", "occurrence")
  key <- c(version_key, "zone")
  versions <- unique(forecasts[, .(first_day, saved_at)])
  grid <- hour_grid(seq(min(versions$first_day), max(versions$first_day) + days - 1L, by = "day"))
  # each file owes six full days unless told otherwise and they are counted in real hours so clock changes are not flagged
  owed <- data.table::CJ(first_day = unique(versions$first_day), ahead = seq_len(days) - 1L)
  owed[, delivery_date := first_day + ahead]
  hours <- merge(owed, grid, by = "delivery_date", allow.cartesian = TRUE)[, version_key, with = FALSE]
  expected <- hours[, .(zone = zones), by = version_key]
  # normal saves land between the morning before and early on the first day covered
  opens <- as.POSIXct(paste(versions$first_day - 1L, "00:00:00"), tz = market_tz)
  closes <- as.POSIXct(paste(versions$first_day + 1L, "00:00:00"), tz = market_tz)
  in_window <- versions$saved_at >= opens & versions$saved_at < closes
  data.table::data.table(
    check = c(
      "missing_versions", "missing_zone_hours", "unexpected_zone_hours",
      "duplicate_zone_hours", "bad_loads", "bad_save_times"
    ),
    failures = c(
      # counted by day so an extra file cannot make up for a missing one
      sum(!file_days %in% versions$first_day),
      nrow(expected[!forecasts, on = key]),
      nrow(forecasts[!expected, on = key]),
      sum(duplicated(forecasts, by = key)),
      # no zone ever uses zero power
      sum(!is.finite(forecasts$load_mw) | forecasts$load_mw <= 0),
      # two save times for one version counts as bad too
      sum(is.na(in_window) | !in_window) + sum(duplicated(versions$first_day))
    )
  )
}

require_forecast_quality <- function(forecasts, zones, days = forecast_days, file_days = day_span(forecasts$first_day)) {
  if (nrow(forecasts) == 0) stop("no forecast rows loaded")
  stop_on_failures(check_forecasts(forecasts, zones, days, file_days), "forecast", file_days)
  forecasts
}
