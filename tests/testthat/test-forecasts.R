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

test_that("forecast days inside the holdout are dropped", {
  f <- forecast_table("2024-12-30", 2)
  cut <- drop_holdout(f, "2025-01-01")
  expect_equal(max(cut$delivery_date), as.Date("2024-12-31"))
  # the first file keeps two days and the second keeps one
  expect_equal(nrow(cut), 3 * 24)
})
