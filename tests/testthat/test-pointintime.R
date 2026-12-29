test_that("signal is the mean spread of the right three days", {
  prices <- flat_prices("2024-06-01", 6)
  # spreads by day are 1 2 4 8 16 32
  prices[, dam := 30 + 2^(as.integer(delivery_date - as.Date("2024-06-01")))]
  s <- signals_for(prices)[hour_local == 10L]
  # june 6 can use june 2 3 and 4 so (2 + 4 + 8) / 3
  expect_equal(s[delivery_date == as.Date("2024-06-06"), signal], 14 / 3)
  # june 4 can use june 1 and 2 so (1 + 2) / 2
  expect_equal(s[delivery_date == as.Date("2024-06-04"), signal], 1.5)
  # june 3 has one day of history which is under the minimum of two
  expect_true(is.na(s[delivery_date == as.Date("2024-06-03"), signal]))
})

test_that("prices published after the deadline cannot move the position", {
  prices <- read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))
  day <- as.Date("2024-03-20")
  before <- signals_for(prices, 7, 3)[delivery_date == day]
  # wreck everything from the day before delivery onward
  tampered <- copy(prices)[delivery_date >= day - 1L, `:=`(dam = dam + 500, rt = rt - 900)]
  after <- signals_for(tampered, 7, 3)[delivery_date == day]
  expect_equal(after$signal, before$signal)
  expect_equal(signal_to_position(after$signal, 1), signal_to_position(before$signal, 1))
})

test_that("a price known in time does move the signal", {
  # without this the leakage test could pass on a signal that ignores everything
  prices <- read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))
  day <- as.Date("2024-03-20")
  before <- signals_for(prices, 7, 3)[delivery_date == day]
  bumped <- copy(prices)[delivery_date == day - 2L, dam := dam + 7]
  after <- signals_for(bumped, 7, 3)[delivery_date == day]
  # seven dollars on one of seven days is one dollar on the mean
  expect_equal(after$signal - before$signal, rep(1, nrow(before)))
})

test_that("the repeated november hour counts as one day of history", {
  prices <- flat_prices("2024-11-02", 4)
  prices[delivery_date == as.Date("2024-11-03") & hour_local == 1L, dam := c(32, 36)]
  s <- signals_for(prices)[delivery_date == as.Date("2024-11-05") & hour_local == 1L]
  expect_equal(s$history_days, 2L)
  # nov 2 spread is 0 and nov 3 averages 2 and 6 so (0 + 4) / 2
  expect_equal(s$signal, 2)
})

test_that("no rows are gained or lost in the join", {
  prices <- flat_prices("2024-03-08", 5, zones = c("WEST", "NORTH"))
  expect_equal(nrow(signals_for(prices)), nrow(prices))
})

test_that("row order cannot change the signal by even one bit", {
  prices <- read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))
  set.seed(3)
  shuffled <- prices[sample(.N)]
  # identical and not expect_equal since a tiny wobble can cross a threshold
  expect_identical(signals_for(shuffled, 7, 3)$signal, signals_for(prices, 7, 3)$signal)
})
