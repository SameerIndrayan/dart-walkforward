market_tz <- "America/New_York"

# one row per real hour of each delivery day so 23 and 25 hour days come out right
hour_grid <- function(dates) {
  dates <- sort(unique(as.Date(dates)))
  days <- lapply(seq_along(dates), function(i) {
    day <- dates[i]
    # local midnight always exists and is never repeated in new york
    start <- as.POSIXct(paste(day, "00:00:00"), tz = market_tz)
    end <- as.POSIXct(paste(day + 1L, "00:00:00"), tz = market_tz)
    # step by elapsed seconds not by clock label
    utc <- seq(as.numeric(start), as.numeric(end) - 3600, by = 3600)
    stamp <- as.POSIXct(utc, origin = "1970-01-01", tz = market_tz)
    data.table::data.table(
      delivery_date = day,
      hour_local = as.integer(format(stamp, "%H", tz = market_tz)),
      hour_utc = as.POSIXct(utc, origin = "1970-01-01", tz = "UTC")
    )
  })
  grid <- data.table::rbindlist(days)
  # 1 am shows up twice in november so number the copies
  grid[, occurrence := seq_len(.N), by = .(delivery_date, hour_local)]
  data.table::setcolorder(grid, c("delivery_date", "hour_local", "occurrence", "hour_utc"))
  grid[]
}

# bids for day d are due early on day d minus 1
bid_deadline <- function(delivery_date, deadline_hour = 5L) {
  label <- sprintf("%s %02d:00:00", as.Date(delivery_date) - 1L, as.integer(deadline_hour))
  as.POSIXct(label, tz = market_tz)
}

# a real time price only counts as known once its whole day is over
realtime_available_at <- function(delivery_date) {
  as.POSIXct(paste(as.Date(delivery_date) + 1L, "00:00:00"), tz = market_tz)
}
