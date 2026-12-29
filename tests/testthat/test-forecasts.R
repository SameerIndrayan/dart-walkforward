# one forecast file where capitl is 1 centrl is 2 and so on up to west at 11
forecast_lines <- function(stamps) {
  c(
    paste0('"', forecast_header, '"', collapse = ","),
    sprintf('"%s",1,2,3,4,5,6,7,8,9,10,11,66', stamps)
  )
}

# zip of csvs whose clock times are new york times like the real ones
local_forecast_zip <- function(saved, env = parent.frame()) {
  dir <- withr::local_tempdir(.local_envir = env)
  withr::local_timezone(market_tz)
  files <- file.path(dir, names(saved))
  for (f in files) writeLines(forecast_lines("03/01/2024 00:00"), f)
  Sys.setFileTime(files, as.POSIXct(saved, tz = market_tz))
  path <- file.path(dir, "forecast.zip")
  utils::zip(path, files, flags = "-jqX")
  path
}

march_extract <- function() read_forecast_extract(repo_path("data", "extract", "forecasts_2024-03-01_2024-03-31.csv"))
november_extract <- function() read_forecast_extract(repo_path("data", "extract", "forecasts_2024-11-01_2024-11-04.csv"))

test_that("every forecast column lands on its price zone", {
  out <- parse_forecast(forecast_lines("03/01/2024 17:00"), unname(forecast_zone_map))
  # written out by hand and not taken from the map
  expected <- c(
    CAPITL = 1, CENTRL = 2, DUNWOD = 3, GENESE = 4, "HUD VL" = 5, LONGIL = 6,
    "MHK VL" = 7, MILLWD = 8, N.Y.C. = 9, NORTH = 10, WEST = 11
  )
  expect_equal(setNames(out$load_mw, out$zone)[names(expected)], expected)
  # the state total of 66 is not a zone
  expect_equal(nrow(out), 11)
  expect_equal(unique(out$delivery_date), as.Date("2024-03-01"))
  expect_equal(unique(out$hour_local), 17L)
})

test_that("the map uses the same zone names as the price config", {
  expect_setequal(forecast_zone_map, yaml::read_yaml(repo_path("config.yml"))$data$zones)
})

test_that("only the zones asked for are kept", {
  out <- parse_forecast(forecast_lines("03/01/2024 00:00"), c("WEST", "HUD VL"))
  expect_equal(out$zone, c("HUD VL", "WEST"))
  expect_equal(out$load_mw, c(5, 11))
})

test_that("swapped columns or an unknown zone stop the parser", {
  lines <- forecast_lines("03/01/2024 00:00")
  swapped <- sub('"Capitl","Centrl"', '"Centrl","Capitl"', lines, fixed = TRUE)
  expect_error(parse_forecast(swapped, "WEST"), "forecast header changed")
  expect_error(parse_forecast(lines, c("WEST", "PJM")), "no forecast column for zone: PJM")
})

test_that("the repeated november hour gets numbered per zone", {
  out <- parse_forecast(forecast_lines(rep("11/03/2024 01:00", 2)), c("WEST", "NORTH"))
  expect_equal(out[zone == "WEST", occurrence], 1:2)
  expect_equal(out[zone == "NORTH", occurrence], 1:2)
})

test_that("each file in the zip is a version with its own save time", {
  path <- local_forecast_zip(c(
    "20240301isolf.csv" = "2024-02-29 07:10:04",
    "20240302isolf.csv" = "2024-03-01 07:46:00"
  ))
  out <- read_forecast_zip(path, "WEST")[order(first_day)]
  expect_equal(out$first_day, as.Date(c("2024-03-01", "2024-03-02")))
  # rounded up a minute then plus 5 hours for est
  expect_equal(format(out$saved_at, tz = "UTC"), c("2024-02-29 12:11:00", "2024-03-01 12:47:00"))
})

test_that("a save 18 seconds past the deadline is late", {
  # same clock time as the real 20210118 file
  path <- local_forecast_zip(c("20210118isolf.csv" = "2021-01-18 05:00:18", "20210120isolf.csv" = "2021-01-19 04:58:30"))
  v <- forecast_versions(path)[order(first_day)]
  expect_false(v$saved_at[1] <= bid_deadline("2021-01-19"))
  expect_true(v$saved_at[2] <= bid_deadline("2021-01-20"))
})

test_that("the save time does not depend on the computers time zone", {
  # 7:30 edt in july is 11:30 utc
  path <- local_forecast_zip(c("20240702isolf.csv" = "2024-07-01 07:30:04"))
  for (tz in c("UTC", "Asia/Tokyo", "America/New_York")) {
    withr::with_timezone(tz, {
      expect_equal(format(forecast_versions(path)$saved_at, tz = "UTC"), "2024-07-01 11:31:00")
    })
  }
})

test_that("a file with an odd name stops the reader", {
  path <- local_forecast_zip(c("notes.csv" = "2024-07-01 07:30:00"))
  expect_error(forecast_versions(path), "unexpected file name")
})

test_that("real spring forecasts have 23 hours in every version", {
  f <- march_extract()
  day <- f[delivery_date == as.Date("2024-03-10") & zone == "WEST"]
  # files named march 5 to march 10 are the ones that reach the 10th
  expect_equal(day[, .N, by = first_day]$N, rep(23, 6))
  expect_false(2L %in% day$hour_local)
  # 31 files of six days less one hour in six of them times two zones
  expect_equal(nrow(f), (31 * 6 * 24 - 6) * 2)
})

test_that("real fall forecasts have 25 hours in every version", {
  f <- november_extract()
  day <- f[delivery_date == as.Date("2024-11-03") & zone == "WEST"]
  expect_equal(day[, .N, by = first_day]$N, c(25, 25, 25))
  expect_equal(day[hour_local == 1L & first_day == as.Date("2024-11-03"), occurrence], 1:2)
  # four files of six days plus one hour in three of them times two zones
  expect_equal(nrow(f), (4 * 6 * 24 + 3) * 2)
})

test_that("real versions of one hour differ and come in save order", {
  # read off the raw nyiso files for 5 pm in new york city on march 10
  f <- march_extract()[delivery_date == as.Date("2024-03-10") & hour_local == 17L & zone == "N.Y.C."]
  # the last three of six
  f <- f[first_day >= as.Date("2024-03-08")]
  expect_equal(f$load_mw, c(5002, 5020, 5107))
  # the zip says 08:40 07:20 and 07:30
  expect_equal(format(f$saved_at), c("2024-03-07 08:41:00", "2024-03-08 07:21:00", "2024-03-09 07:31:00"))
})

test_that("real forecasts and prices join hour for hour on clock change days", {
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  prices <- read_extract(repo_path("data", "extract", "prices_2024-11-01_2024-11-04.csv"))
  day <- as.Date("2024-11-03")
  joined <- merge(prices[delivery_date == day], november_extract()[delivery_date == day & first_day == day], by = key)
  expect_equal(nrow(joined), 25 * 2)
})

test_that("forecast days inside the holdout are dropped", {
  f <- forecast_table("2024-12-30", 2)
  cut <- drop_holdout(f, "2025-01-01")
  expect_equal(max(cut$delivery_date), as.Date("2024-12-31"))
  # the first file keeps two days and the second keeps one
  expect_equal(nrow(cut), 3 * 24)
})
