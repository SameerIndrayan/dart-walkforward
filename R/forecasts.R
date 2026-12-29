# forecast column name on the left and price zone name on the right
forecast_zone_map <- c(
  "Capitl" = "CAPITL", "Centrl" = "CENTRL", "Dunwod" = "DUNWOD", "Genese" = "GENESE",
  "Hud Vl" = "HUD VL", "Longil" = "LONGIL", "Mhk Vl" = "MHK VL", "Millwd" = "MILLWD",
  "N.Y.C." = "N.Y.C.", "North" = "NORTH", "West" = "WEST"
)

# the last column is the state total which is not a zone
forecast_header <- c("Time Stamp", names(forecast_zone_map), "NYISO")

# every file covers the day in its name and the five after it
forecast_days <- 6L

parse_forecast <- function(lines, zones) {
  lines <- gsub('"', "", lines[nzchar(lines)], fixed = TRUE)
  header <- strsplit(lines[1], ",", fixed = TRUE)[[1]]
  # columns are matched by place below so a new order has to stop here
  if (!identical(header, forecast_header)) stop("forecast header changed: ", lines[1])
  unknown <- setdiff(zones, forecast_zone_map)
  if (length(unknown) > 0) stop("no forecast column for zone: ", paste(unknown, collapse = ", "))
  wide <- data.table::fread(text = lines, header = TRUE)
  data.table::setnames(wide, c("stamp", forecast_zone_map, "total"))
  if (!is.character(wide$stamp)) stop("could not read forecast time stamps")
  wide[, `:=`(
    delivery_date = as.Date(substr(stamp, 1, 10), format = "%m/%d/%Y"),
    hour_local = as.integer(substr(stamp, 12, 13))
  )]
  # number the repeated november hour before going long
  wide[, occurrence := seq_len(.N), by = .(delivery_date, hour_local)]
  out <- data.table::melt(
    wide,
    id.vars = c("delivery_date", "hour_local", "occurrence"), measure.vars = zones,
    variable.name = "zone", value.name = "load_mw", variable.factor = FALSE
  )
  out[, load_mw := as.numeric(load_mw)]
  data.table::setorder(out, delivery_date, hour_local, occurrence, zone)
  out[]
}

# one row per file in the zip with the day it is named for and when it was saved
forecast_versions <- function(zip_path) {
  members <- utils::unzip(zip_path, list = TRUE)
  if (!all(grepl("^[0-9]{8}isolf\\.csv$", members$Name))) stop("unexpected file name in ", basename(zip_path))
  # the zip clock is new york time with no zone written down
  minute <- as.POSIXct(format(members$Date, "%Y-%m-%d %H:%M"), format = "%Y-%m-%d %H:%M", tz = market_tz)
  data.table::data.table(
    member = members$Name,
    first_day = as.Date(substr(members$Name, 1, 8), format = "%Y%m%d"),
    # unzip cuts off the seconds so round up or 05:00:18 would pass a 5 am deadline
    saved_at = minute + 60
  )
}

read_forecast_zip <- function(zip_path, zones) {
  versions <- forecast_versions(zip_path)
  data.table::rbindlist(lapply(seq_len(nrow(versions)), function(i) {
    rows <- parse_forecast(read_zip_member(zip_path, versions$member[i]), zones)
    data.table::data.table(first_day = versions$first_day[i], saved_at = versions$saved_at[i], rows)
  }))
}

read_forecast_extract <- function(path) {
  out <- data.table::fread(path)
  # fread gives its own date class and utc times so match what the zip reader returns
  for (col in c("first_day", "delivery_date")) data.table::set(out, j = col, value = as.Date(as.character(out[[col]])))
  data.table::setattr(out$saved_at, "tzone", market_tz)
  out[, load_mw := as.numeric(load_mw)][]
}

# december files reach into january so cut the days that belong to the holdout
drop_holdout <- function(forecasts, holdout_start) {
  forecasts[delivery_date < as.Date(holdout_start)]
}
