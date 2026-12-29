test_that("spring day has 23 hours and no 2 am", {
  g <- hour_grid("2024-03-10")
  expect_equal(nrow(g), 23)
  expect_false(2L %in% g$hour_local)
  # midnight est is 05 utc
  expect_equal(format(g$hour_utc[1], tz = "UTC"), "2024-03-10 05:00:00")
})

test_that("fall day has 25 hours and two different 1 am rows", {
  g <- hour_grid("2024-11-03")
  expect_equal(nrow(g), 25)
  expect_equal(g[hour_local == 1L, occurrence], 1:2)
  expect_equal(diff(as.numeric(g[hour_local == 1L, hour_utc])), 3600)
})

test_that("normal day has 24 hours", {
  expect_equal(hour_grid("2024-06-01")$hour_local, 0:23)
})

test_that("bid deadline is 5 am new york the day before", {
  # 5 am edt is 09 utc and 5 am est is 10 utc
  expect_equal(format(bid_deadline("2024-06-02"), tz = "UTC"), "2024-06-01 09:00:00")
  expect_equal(format(bid_deadline("2024-01-02"), tz = "UTC"), "2024-01-01 10:00:00")
})

test_that("yesterdays real time prices are too late for tomorrows bid", {
  deadline <- bid_deadline("2024-06-10")
  expect_true(realtime_available_at("2024-06-08") <= deadline)
  expect_false(realtime_available_at("2024-06-09") <= deadline)
})
