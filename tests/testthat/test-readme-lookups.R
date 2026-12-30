# two strategies over five days with numbers small enough to add up by hand
small_results <- function() {
  days <- as.Date(c("2022-11-30", "2022-12-01", "2022-12-24", "2023-01-05", "2024-01-05"))
  list(
    daily = data.table(
      strategy = rep(c("a", "random"), each = 5), delivery_date = rep(days, 2),
      pnl = c(10, -4, 30, 2, -8, 1, 1, 1, 1, 1), mwh = c(5, 2, 10, 1, 2, 1, 1, 1, 1, 1)
    ),
    # a makes 30 on 20 mwh and each mwh paid 0.5
    summary = data.table(
      strategy = c("a", "random"), net_per_mwh = c(1.5, 1), break_even_cost = c(2, 1.5),
      net_per_mwh_low = c(-0.75, 0), net_per_mwh_high = c(3.25, 2)
    ),
    concentration = data.table(
      strategy = "a", dropped = c("best", "best", "both"), days_each_side = c(1, 2, 1), net_pnl = c(0, -10, 8), sharpe = c(0, -1, 0.5)
    ),
    log = data.table(config_hash = c("x", "y", "x"), signal = c("up", "down", "up"), test_mwh = c(1, 2, 3)),
    overfit_winners = data.table(blocks_2022 = c(1, 0, 1), signal = c("up", "up", "down"), splits = c(6, 5, 4), missed = c(1, 5, 4))
  )
}

test_that("profit is added up over the days that pass", {
  r <- small_results()
  expect_equal(net_on(r, "a", on_storm), 30)
  # 30 on the storm day minus 4
  expect_equal(net_on(r, "a", in_december_2022), 26)
  expect_equal(net_on(r, "a", Negate(in_december_2022)), 4)
  expect_equal(net_on(r, "a", in_2022), 36)
  expect_equal(net_on(r, "a", after_2022), -6)
  expect_equal(best_days(r, "a")$pnl, c(30, 10, 2, -4, -8))
  expect_equal(monthly_net(r, "a")[month == "2022-12", net], 26)
  # december counts once and so do the other three
  expect_equal(nrow(monthly_net(r, "a")), 4)
})

test_that("the break-even puts the cost back on", {
  r <- small_results()
  expect_equal(charged_cost(r), 0.5)
  # 36 dollars on 17 mwh after a cost of 0.5
  expect_equal(even_on(r, "a", in_2022), 0.5 + 36 / 17)
  # loses 6 on 3 mwh
  expect_equal(even_on(r, "a", after_2022), -1.5)
})

test_that("an interval is written low to high and can be moved", {
  r <- small_results()
  expect_equal(interval_text(r, "a", "net_per_mwh", cents), "-$0.75 to $3.25")
  expect_equal(interval_text(r, "a", "net_per_mwh", cents, shift = 0.5), "-$0.25 to $3.75")
})

test_that("one number comes back for a strategy and the days it dropped", {
  r <- small_results()
  expect_equal(summary_value(r, "a", "break_even_cost"), 2)
  expect_equal(dropped_value(r, "a", "best", 2), -10)
  expect_equal(dropped_value(r, "a", "both", 1, "sharpe"), 0.5)
})

test_that("a share is part of the whole column", {
  table <- data.table(net = c(6, 3, 1))
  expect_equal(share_of(table, c(TRUE, FALSE, TRUE), "net"), 0.7)
})

test_that("a corrected setup counts once with its newest row", {
  setups <- newest_setups(small_results())
  expect_equal(setups[order(config_hash), test_mwh], c(3, 2))
})

test_that("tries are per signal and have to be even", {
  setups <- data.table(signal = c("up", "up", "down", "down"), threshold = c("0", "1", "0", "picked"))
  expect_equal(tries_per_signal(setups, setups$threshold == "0"), 1)
  # up was tried twice without picking and down once
  expect_error(tries_per_signal(setups, setups$threshold != "picked"), "not tried the same number of times")
})

test_that("miss rates join the winners with the same number of 2022 blocks", {
  out <- miss_rates(small_results())
  expect_equal(out$blocks_2022, c(0, 1))
  # 1 and 4 misses in 6 and 4 splits
  expect_equal(out$rate, c(1, 0.5))
})
