# five hours over two days small enough to add up by hand
hand_table <- function() {
  data.table(
    delivery_date = as.Date(c("2024-06-01", "2024-06-01", "2024-06-01", "2024-06-01", "2024-06-02")),
    dam = c(40, 40, 25, 30, 50), rt = c(30, 55, 35, 30, 49)
  )
}

# sell sell buy flat then sell
hand_position <- c(1, 1, -1, 0, 1)

hand_daily <- function(cost, position = hand_position) {
  cbind(strategy = "hand", daily_pnl(hand_table(), position, cost))
}

test_that("break-even matches the hand calculation", {
  # gross is 10 - 15 + 10 + 0 = 5 on day one and 1 on day two so 6 over 4 mwh
  out <- break_even(hand_daily(0.5), 0.5, 0.1)
  expect_equal(out$break_even_cost, 1.5)
  # 0.10 of that is the fee
  expect_equal(out$break_even_slippage, 1.4)
  # charging exactly that in the real scoring code leaves nothing
  expect_equal(sum(hand_daily(1.5)$pnl), 0)
  # a cent less makes four cents and a cent more loses four
  expect_equal(sum(hand_daily(1.49)$pnl), 0.04)
  expect_equal(sum(hand_daily(1.51)$pnl), -0.04)
})

test_that("break-even does not depend on the cost or size it was scored with", {
  for (cost in c(0, 0.3833, 4)) expect_equal(break_even(hand_daily(cost), cost, 0)$break_even_cost, 1.5)
  expect_equal(break_even(hand_daily(0.5, 3 * hand_position), 0.5, 0)$break_even_cost, 1.5)
})

test_that("a book that loses before costs has a negative break-even", {
  # the other side of every trade
  expect_equal(break_even(hand_daily(0.5, -hand_position), 0.5, 0)$break_even_cost, -1.5)
})

test_that("a book that never trades has no break-even", {
  expect_true(is.na(break_even(hand_daily(0.5, rep(0, 5)), 0.5, 0)$break_even_cost))
})

test_that("rescoring gives the same days as charging the new cost from the start", {
  daily <- hand_daily(0.5)
  expect_equal(rescore_daily(daily, 0.5, 2), hand_daily(2))
  # 5 minus 3 mwh at 2 and 1 minus 1 mwh at 2
  expect_equal(rescore_daily(daily, 0.5, 2)$pnl, c(-1, -1))
  # the table that came in is left alone
  expect_equal(daily, hand_daily(0.5))
})

test_that("the sweep has every cost once and the numbers worked out by hand", {
  out <- sweep_costs(hand_daily(0.5), 0.5, list(max_per_mwh = 3, step_per_mwh = 1))
  expect_equal(out$cost_per_mwh, c(0, 0.5, 1, 2, 3))
  # 6 minus 4 mwh times the cost
  expect_equal(out$net_pnl, c(6, 4, 2, -2, -6))
  expect_equal(out$net_per_mwh, c(1.5, 1, 0.5, -0.5, -1.5))
  # at no cost the days are 5 and 1 with mean 3 and standard deviation 4 / sqrt(2)
  expect_equal(out$sharpe[1], 3 / (4 / sqrt(2)) * sqrt(365))
  # a cost already on the grid is not listed twice
  expect_equal(cost_grid(list(max_per_mwh = 0.2, step_per_mwh = 0.05), 0.15), c(0, 0.05, 0.1, 0.15, 0.2))
})

test_that("the cost figure is written and copes with a signal that never trades", {
  daily <- rbind(
    hand_daily(0.5)[, strategy := "lagged_dart"],
    hand_daily(0.5, rep(0, 5))[, strategy := "ridge"],
    hand_daily(0.5, rep(1, 5))[, strategy := "always_sell"]
  )
  path <- withr::local_tempfile(fileext = ".png")
  sweep <- sweep_costs(daily, 0.5, list(max_per_mwh = 2, step_per_mwh = 0.5))
  expect_no_warning(plot_costs(sweep, break_even(daily, 0.5, 0.1), 0.5, path))
  expect_gt(file.size(path), 0)
})
