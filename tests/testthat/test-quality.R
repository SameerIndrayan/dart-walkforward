failures <- function(prices, zones = "WEST") {
  r <- check_prices(prices, zones)
  setNames(r$failures, r$check)
}

test_that("each kind of damage is counted by its own check", {
  good <- flat_prices("2024-06-01", 2)
  expect_equal(sum(failures(good)), 0)
  expect_equal(failures(good[-5])[["missing_zone_hours"]], 1)
  expect_equal(failures(rbind(good, good[1]))[["duplicate_zone_hours"]], 1)
  holed <- copy(good)[3, rt := NA]
  expect_equal(failures(holed)[["missing_prices"]], 1)
  shifted <- copy(good)[1, hour_local := 24L]
  expect_equal(failures(shifted)[["unexpected_zone_hours"]], 1)
})

test_that("a zone that vanished counts all its hours", {
  good <- flat_prices("2024-06-01", 1)
  expect_equal(failures(good, c("WEST", "NORTH"))[["missing_zone_hours"]], 24)
})

test_that("a whole missing day in the middle is caught", {
  gap <- flat_prices("2024-06-01", 3)[delivery_date != as.Date("2024-06-02")]
  expect_equal(failures(gap)[["missing_zone_hours"]], 24)
})

test_that("the run stops when quality fails", {
  day <- as.Date("2024-06-01")
  expect_error(require_quality(flat_prices(day, 1)[-1], "WEST", day), "missing_zone_hours 1")
  expect_error(require_quality(flat_prices(day, 1)[0], "WEST", day), "no price rows")
})

test_that("a whole day missing at either end is caught", {
  days <- as.Date("2024-06-01") + 0:2
  good <- flat_prices("2024-06-01", 3)
  expect_equal(nrow(require_quality(good, "WEST", days)), 72)
  expect_error(require_quality(good[delivery_date != days[1]], "WEST", days), "missing_zone_hours 24 (expected 2024-06-01 to 2024-06-03)", fixed = TRUE)
  expect_error(require_quality(good[delivery_date != days[3]], "WEST", days), "missing_zone_hours 24")
  # a day nobody asked for is wrong too
  expect_error(require_quality(good, "WEST", days[1:2]), "unexpected_zone_hours 24")
  # the last day of march 2024 has 24 hours and the 10th only 23
  march <- sample_prices()[delivery_date != as.Date("2024-03-31")]
  expect_error(require_quality(march, c("N.Y.C.", "WEST"), month_days("2024-03-01", "2024-03-01")), "missing_zone_hours 48")
})

test_that("a forecast file missing at either end is caught", {
  days <- as.Date("2024-06-01") + 0:2
  good <- forecast_table("2024-06-01", 3)
  check <- function(f) require_forecast_quality(f, "WEST", file_days = days)
  expect_equal(nrow(check(good)), 3 * 6 * 24)
  expect_error(check(good[first_day != days[1]]), "missing_versions 1")
  expect_error(check(good[first_day != days[3]]), "missing_versions 1")
  # one file too many must not make up for the one that is gone
  expect_error(check(forecast_table("2024-06-02", 3)), "missing_versions 1")
})

forecast_failures <- function(forecasts, zones = "WEST") {
  r <- check_forecasts(forecasts, zones)
  setNames(r$failures, r$check)
}

test_that("each kind of forecast damage is counted by its own check", {
  good <- forecast_table("2024-06-01", 3)
  expect_equal(sum(forecast_failures(good)), 0)
  only <- function(damaged, check, n) {
    f <- forecast_failures(damaged)
    expect_equal(f[[check]], n)
    # nothing else should light up
    expect_equal(sum(f), n)
  }
  only(good[-5], "missing_zone_hours", 1)
  only(rbind(good, good[1]), "duplicate_zone_hours", 1)
  only(copy(good)[3, load_mw := NA], "bad_loads", 1)
  only(copy(good)[3, load_mw := 0], "bad_loads", 1)
  only(good[first_day != as.Date("2024-06-02")], "missing_versions", 1)
  # a seventh day is more than a file should have
  extra <- copy(good[.N])[, delivery_date := delivery_date + 1L]
  only(rbind(good, extra), "unexpected_zone_hours", 1)
})

test_that("odd save times are caught and a late resave is not", {
  resave <- function(time) {
    f <- forecast_table("2024-06-01", 2)
    f[first_day == as.Date("2024-06-02"), saved_at := as.POSIXct(time, tz = market_tz)]
    forecast_failures(f)[["bad_save_times"]]
  }
  # ten real files were saved again around 5 am on their first day
  expect_equal(resave("2024-06-02 05:31:00"), 0)
  expect_equal(resave("2024-06-03 00:00:00"), 1)
  expect_equal(resave("2024-05-31 23:59:00"), 1)
  expect_equal(resave(NA_character_), 1)
  # one version cannot have two save times
  split <- forecast_table("2024-06-01", 1)[1, saved_at := saved_at + 60]
  expect_equal(forecast_failures(split)[["bad_save_times"]], 1)
})

test_that("23 and 25 hour days pass and a 24 hour version of them fails", {
  spring <- forecast_table("2024-03-10", 1)
  fall <- forecast_table("2024-11-03", 1)
  expect_equal(nrow(spring), 6 * 24 - 1)
  expect_equal(nrow(fall), 6 * 24 + 1)
  expect_equal(sum(forecast_failures(spring)), 0)
  expect_equal(sum(forecast_failures(fall)), 0)
  # a made up 2 am on the day that skips it
  ghost <- copy(spring[1])[, hour_local := 2L]
  expect_equal(forecast_failures(rbind(spring, ghost))[["unexpected_zone_hours"]], 1)
  # the second 1 am left out
  expect_equal(forecast_failures(fall[occurrence == 1L])[["missing_zone_hours"]], 1)
})

test_that("a zone missing from every forecast counts all its hours", {
  expect_equal(forecast_failures(forecast_table("2024-06-01", 1), c("WEST", "NORTH"))[["missing_zone_hours"]], 144)
})

test_that("both committed forecast extracts pass", {
  for (name in c("forecasts_2024-03-01_2024-03-31.csv", "forecasts_2024-11-01_2024-11-04.csv")) {
    f <- read_forecast_extract(repo_path("data", "extract", name))
    expect_true(all(check_forecasts(f, c("N.Y.C.", "WEST"))$failures == 0))
  }
})

test_that("the run stops when forecast quality fails", {
  expect_error(require_forecast_quality(forecast_table("2024-06-01", 1)[-1], "WEST"), "forecast quality failed: missing_zone_hours 1")
  expect_error(require_forecast_quality(forecast_table("2024-06-01", 1)[0], "WEST"), "no forecast rows")
})

test_that("a file without its sixth day only passes a five day check", {
  f <- forecast_table("2024-06-01", 3)
  # the second file ends a day early like two files in 2025
  short <- f[!(first_day == as.Date("2024-06-02") & delivery_date == as.Date("2024-06-07"))]
  expect_error(require_forecast_quality(short, "WEST"), "missing_zone_hours 24")
  five <- short[delivery_date < first_day + 5L]
  expect_equal(nrow(require_forecast_quality(five, "WEST", 5L)), 3 * 5 * 24)
  # a hole closer to the bid still stops the run
  expect_error(require_forecast_quality(five[!(first_day == as.Date("2024-06-02") & hour_local == 7)], "WEST", 5L), "missing_zone_hours 5")
})
