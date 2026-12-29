# made up trading rule so a leaked forecast would show up as a flipped position
load_level <- c(N.Y.C. = 5000, WEST = 1550)
position_from_load <- function(joined) {
  signal_to_position(joined$load_mw - load_level[joined$zone], 0)
}
# mirror a load around its level so its position has to flip
mirror_load <- function(load, zone) 2 * load_level[zone] - load

march_forecasts <- function() read_forecast_extract(repo_path("data", "extract", "forecasts_2024-03-08_2024-03-12.csv"))

# days that have at least one file saved in time in the sample
march_days <- as.Date("2024-03-09") + 0:4

test_that("forecasts saved after the deadline cannot move a position", {
  forecasts <- march_forecasts()
  for (i in seq_along(march_days)) {
    bids <- bid_table(march_days[i], c("N.Y.C.", "WEST"))
    before <- bid_forecasts_for(bids, forecasts)
    late <- forecasts$saved_at > bid_deadline(march_days[i])
    # rewrite every late forecast for every day and not just this one
    tampered <- copy(forecasts)[late, load_mw := mirror_load(load_mw, zone)]
    after <- bid_forecasts_for(bids, tampered)
    expect_equal(position_from_load(after), position_from_load(before))
    expect_identical(after, before)
    # both sides are traded so the check is not passing on a constant
    expect_setequal(position_from_load(before), c(-1, 1))
    # the sample ends on march 12 so only the 13th has no late file for its own hours
    expect_equal(any(late & forecasts$delivery_date == march_days[i]), march_days[i] < as.Date("2024-03-13"))
  }
})

test_that("changing the forecast that was in time flips every position", {
  # without this the leakage test could pass on a join that returns anything fixed
  forecasts <- march_forecasts()
  day <- as.Date("2024-03-10")
  bids <- bid_table(day, c("N.Y.C.", "WEST"))
  changed <- copy(forecasts)[first_day == day - 1L, load_mw := mirror_load(load_mw, zone)]
  before <- position_from_load(bid_forecasts_for(bids, forecasts))
  expect_equal(position_from_load(bid_forecasts_for(bids, changed)), -before)
})

test_that("the real march 10 bid gets the march 9 file", {
  out <- bid_forecasts_for(bid_table("2024-03-10", "N.Y.C."), march_forecasts())[hour_local == 17L]
  # versions are 5002 then 5020 then 5107 and the last came out at 7:31 after the 5 am deadline
  expect_equal(out$load_mw, 5020)
  expect_equal(out$first_day, as.Date("2024-03-09"))
  expect_equal(format(out$saved_at), "2024-03-08 07:21:00")
  expect_equal(format(out$bid_deadline), "2024-03-09 05:00:00")
})

# versions named june 1 to 5 with loads 100 200 300 400 500
june_forecasts <- function() {
  forecast_table("2024-06-01", 5)[, load_mw := 100 * as.integer(first_day - as.Date("2024-05-31"))][]
}
june_5 <- function(forecasts) bid_forecasts_for(bid_table("2024-06-05"), forecasts)

resave <- function(forecasts, day, when) {
  copy(forecasts)[first_day == as.Date(day), saved_at := as.POSIXct(when, tz = market_tz)]
}

test_that("a late file falls back to the version before it", {
  f <- june_forecasts()
  # the june 4 file is saved june 3 at 7:30 so it makes the june 4 5 am deadline
  expect_equal(unique(june_5(f)$load_mw), 400)
  # a minute late means the june 3 file
  late <- june_5(resave(f, "2024-06-04", "2024-06-04 05:01:00"))
  expect_equal(nrow(late), 24)
  expect_equal(unique(late$load_mw), 300)
  expect_equal(unique(late$first_day), as.Date("2024-06-03"))
  # two late in a row means the june 2 file
  both <- resave(resave(f, "2024-06-04", "2024-06-04 05:01:00"), "2024-06-03", "2024-06-04 05:02:00")
  expect_equal(unique(june_5(both)$load_mw), 200)
})

test_that("a save time equal to the deadline is in time", {
  # save times are rounded up so 5:00 here was really before 5:00
  on_time <- resave(june_forecasts(), "2024-06-04", "2024-06-04 05:00:00")
  expect_equal(unique(june_5(on_time)$load_mw), 400)
})

test_that("a bid with no forecast in time is kept as missing", {
  # the first file only comes out after the june 1 deadline
  out <- bid_forecasts_for(bid_table(c("2024-06-01", "2024-06-02")), june_forecasts())
  expect_equal(nrow(out), 48)
  expect_true(all(is.na(out[delivery_date == as.Date("2024-06-01"), load_mw])))
  expect_equal(unique(out[delivery_date == as.Date("2024-06-02"), load_mw]), 100)
})

test_that("clock change days keep every hour and do not mix the two 1 am rows", {
  days <- as.Date(c("2024-03-10", "2024-11-03"))
  f <- rbind(forecast_table("2024-03-09", 1), forecast_table("2024-11-02", 1))
  f[occurrence == 2L, load_mw := 2000]
  out <- bid_forecasts_for(bid_table(days), f)
  expect_equal(out[, .N, by = delivery_date]$N, c(23, 25))
  expect_equal(out[delivery_date == days[2] & hour_local == 1L, load_mw], c(1000, 2000))
  expect_false(anyNA(out$load_mw))
})

test_that("two files with one save time resolve to the later named one in any row order", {
  f <- resave(june_forecasts(), "2024-06-03", "2024-06-03 07:30:00")
  set.seed(5)
  expect_equal(unique(june_5(f)$load_mw), 400)
  expect_identical(june_5(f[sample(.N)]), june_5(f))
})
