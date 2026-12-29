test_that("all strategies are scored on the same days", {
  table <- flat_prices("2024-06-01", 2, dam = 31, rt = 30)
  # one signal stays flat and the other always buys
  runs <- rbind(copy(table)[, `:=`(strategy = "flat", position_mw = 0)], table[, `:=`(strategy = "buy", position_mw = -1)])
  daily <- compare_strategies(runs, 1, 0.25, seed = 7)
  s <- summarise_strategies(daily)
  expect_equal(s$strategy, c("flat", "buy", "always_sell", "random"))
  expect_equal(s$days, c(2, 2, 2, 2))
  # over 48 hours flat makes nothing and buy loses 1.25 an hour and always sell keeps 0.75
  expect_equal(s$net_pnl[1:3], c(0, -60, 36))
  expect_equal(s$mwh, c(0, 48, 48, 48))
})

test_that("signals tested on different rows are refused", {
  a <- flat_prices("2024-06-01", 2)[, `:=`(strategy = "a", position_mw = 0)]
  b <- copy(a)[, strategy := "b"]
  expect_error(compare_strategies(rbind(a, b[-1]), 1, 0.25, seed = 7), "same rows: b")
  # a different price on one row is just as unfair
  expect_error(compare_strategies(rbind(a, b[5, rt := 99]), 1, 0.25, seed = 7), "same rows: b")
})

test_that("random baseline repeats for the same seed", {
  table <- flat_prices("2024-06-01", 5)
  a <- random_position(table, 2, 7)
  expect_equal(a, random_position(table, 2, 7))
  expect_setequal(a, c(-2, 2))
})
