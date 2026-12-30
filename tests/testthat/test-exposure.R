# two zones two hours and two days small enough to add up by hand
exposure_rows <- function() {
  data.table(
    delivery_date = as.Date(rep(c("2024-06-01", "2024-06-02"), each = 4)),
    hour_local = rep(c(0L, 0L, 1L, 1L), 2),
    occurrence = 1L,
    zone = rep(c("NORTH", "WEST"), 4),
    dam = c(40, 40, 25, -30, 50, 20, 30, 10),
    rt = c(30, 55, 35, -30, 49, 20, 33, 14)
  )
}

# sell sell buy flat then sell flat buy buy
exposure_position <- c(1, 1, -1, 0, 1, 0, -1, -1)

# one strategy with the days 5 -3 10 1 -8 and 2 mwh each day
five_days <- function() {
  data.table(strategy = "hand", delivery_date = as.Date("2024-06-01") + 0:4, pnl = c(5, -3, 10, 1, -8), mwh = 2)
}

test_that("profit by zone and hour matches the hand calculation", {
  out <- zone_hour_pnl(exposure_rows(), exposure_position, 0.5)
  expect_equal(out$zone, c("NORTH", "NORTH", "WEST", "WEST"))
  expect_equal(out$hour_local, c(0, 1, 0, 1))
  # north hour 0 is 10 + 1 less 1 of cost and north hour 1 is 10 + 3 less 1
  # west hour 0 is -15 less 0.5 and west hour 1 is 4 less 0.5
  expect_equal(out$net_pnl, c(10, 12, -15.5, 3.5))
  expect_equal(out$sold_mwh, c(2, 0, 1, 0))
  expect_equal(out$bought_mwh, c(0, 2, 0, 1))
  expect_equal(out$mwh, c(2, 2, 1, 1))
  expect_equal(out$day_ahead_value, c(90, 55, 40, 10))
  expect_equal(out$hours, rep(2, 4))
})

test_that("a negative day-ahead price still counts as value traded", {
  out <- zone_hour_pnl(exposure_rows()[4], 1, 0.5)
  expect_equal(out$day_ahead_value, 30)
})

test_that("turnover matches the hand calculation", {
  exposure <- cbind(strategy = "hand", zone_hour_pnl(exposure_rows(), 2 * exposure_position, 0.5))
  out <- turnover(exposure, 2, 2)
  # 6 trades of 2 mw over 2 days
  expect_equal(out$mwh_per_day, 6)
  # 6 of the 8 chances were taken
  expect_equal(out$share_of_limit, 0.75)
  expect_equal(out$day_ahead_value, 2 * (90 + 55 + 40 + 10))
})

test_that("zone and hour totals add up to the headline on real prices for every strategy", {
  rows <- sample_prices()
  # sell one day buy the next and rest on the third
  rows[, `:=`(strategy = "cycle", position_mw = (as.integer(delivery_date) %% 3) - 1)]
  headline <- summarise_strategies(compare_strategies(rows, 1, 0.3833, seed = 7))
  exposure <- strategy_exposure(rows, 1, 0.3833, seed = 7)
  # two zones and 24 hours for each of the three
  expect_equal(nrow(exposure), 3 * 2 * 24)
  total <- exposure[, .(net_pnl = sum(net_pnl), mwh = sum(mwh)), by = strategy]
  expect_equal(total$strategy, headline$strategy)
  expect_equal(total$net_pnl, headline$net_pnl)
  expect_equal(total$mwh, headline$mwh)
  expect_equal(exposure[, sum(sold_mwh + bought_mwh), by = strategy]$V1, headline$mwh)
  # adding zones first and hours after gives the same
  expect_equal(exposure[, sum(net_pnl), by = .(strategy, zone)][, sum(V1), by = strategy]$V1, headline$net_pnl)
  expect_equal(exposure[, sum(net_pnl), by = .(strategy, hour_local)][, sum(V1), by = strategy]$V1, headline$net_pnl)
})

test_that("clock change days keep every real hour", {
  # november 3 has 1 am twice and march 10 has no 2 am
  fall <- zone_hour_pnl(flat_prices("2024-11-03", 1, dam = 31), 1, 0.25)
  expect_equal(fall$hours, c(1, 2, rep(1, 22)))
  expect_equal(fall$net_pnl, 0.75 * fall$hours)
  spring <- zone_hour_pnl(flat_prices("2024-03-10", 1, dam = 31), 1, 0.25)
  expect_equal(spring$hour_local, setdiff(0:23, 2))
})

test_that("dropping days matches the hand calculation", {
  out <- profit_concentration(five_days(), counts = 1:2)
  expect_equal(out$dropped, c("none", rep(c("best", "worst", "both"), each = 2)))
  expect_equal(out$days_each_side, c(0, 1, 2, 1, 2, 1, 2))
  # 5 total then less 10 and 5 then plus 8 and 3 then both at once
  expect_equal(out$net_pnl, c(5, -5, -10, 13, 16, 3, 1))
  expect_equal(out$days_left, c(5, 4, 3, 4, 3, 3, 1))
  expect_equal(out$net_per_mwh, c(0.5, -5 / 8, -10 / 6, 13 / 8, 16 / 6, 0.5, 0.5))
  # 5 -3 and 1 are left with mean 1 and standard deviation 4
  expect_equal(out[dropped == "both" & days_each_side == 1, sharpe], 0.25 * sqrt(365))
  # one day has no spread
  expect_true(is.na(out[dropped == "both" & days_each_side == 2, sharpe]))
})

test_that("each strategy drops its own days", {
  mirror <- five_days()[, `:=`(strategy = "mirror", pnl = -pnl)]
  out <- profit_concentration(rbind(five_days(), mirror), counts = 1L)
  # the best day of one is the worst day of the other
  expect_equal(out[strategy == "mirror" & dropped == "best", net_pnl], -out[strategy == "hand" & dropped == "worst", net_pnl])
})

test_that("dropping more days than there are is left empty", {
  out <- profit_concentration(five_days(), counts = c(3L, 5L))
  # three from each end is six days
  expect_equal(is.na(out$net_pnl), c(FALSE, FALSE, TRUE, FALSE, TRUE, TRUE, TRUE))
  expect_equal(out$days_left[7], 0)
})

test_that("tied days are dropped once each", {
  flat <- five_days()[, pnl := 2]
  # five equal days less one from each end leaves three
  expect_equal(profit_concentration(flat, counts = 1L)[dropped == "both", net_pnl], 6)
})

test_that("the heatmap is written and leaves its table alone", {
  rows <- exposure_rows()[, `:=`(strategy = "lagged_dart", position_mw = exposure_position)]
  exposure <- strategy_exposure(rows, 1, 0.5, seed = 7)
  before <- copy(exposure)
  path <- withr::local_tempfile(fileext = ".png")
  expect_no_warning(plot_exposure(exposure, path))
  expect_gt(file.size(path), 0)
  # filtering may leave a lookup index behind and that is fine
  expect_equal(exposure, before, check.attributes = FALSE)
})
