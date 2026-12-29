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
  expect_error(require_quality(flat_prices("2024-06-01", 1)[-1], "WEST"), "missing_zone_hours 1")
  expect_error(require_quality(flat_prices("2024-06-01", 1)[0], "WEST"), "no price rows")
})
