test_that("all strategies are scored on the same days", {
  table <- flat_prices("2024-06-01", 2, dam = 31, rt = 30)
  table[, position_mw := 0]
  daily <- compare_strategies(table, 1, 0.25, seed = 7)
  s <- summarise_strategies(daily)
  expect_equal(s$strategy, c("lagged_dart", "always_sell", "random"))
  expect_equal(s$days, c(2, 2, 2))
  # flat book makes nothing and always sell keeps 0.75 on each of 48 hours
  expect_equal(s$net_pnl[1:2], c(0, 36))
  expect_equal(s$mwh, c(0, 48, 48))
})

test_that("random baseline repeats for the same seed", {
  table <- flat_prices("2024-06-01", 5)
  a <- random_position(table, 2, 7)
  expect_equal(a, random_position(table, 2, 7))
  expect_setequal(a, c(-2, 2))
})
