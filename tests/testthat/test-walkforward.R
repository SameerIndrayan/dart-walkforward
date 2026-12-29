test_that("fold dates match a hand drawn calendar", {
  f <- make_folds("2024-01-01", "2024-01-20", train_days = 10, test_days = 5, embargo_days = 2)
  # train jan 1 to 10 then skip 11 and 12 then test 13 to 17
  expect_equal(f$train_start, as.Date(c("2024-01-01", "2024-01-06")))
  expect_equal(f$train_end, as.Date(c("2024-01-10", "2024-01-15")))
  expect_equal(f$test_start, as.Date(c("2024-01-13", "2024-01-18")))
  expect_equal(f$test_end, as.Date(c("2024-01-17", "2024-01-20")))
})

test_that("train and test never touch and test days are used once", {
  f <- make_folds("2021-01-01", "2024-12-31", 180, 30, 2)
  expect_true(all(as.integer(f$test_start - f$train_end) == 3L))
  expect_true(all(f$test_start[-1] == f$test_end[-nrow(f)] + 1L))
  expect_true(all(as.integer(f$train_end - f$train_start) == 179L))
})

test_that("unsafe windows are refused", {
  expect_error(make_folds("2024-01-01", "2024-02-01", 10, 5, 0), "embargo")
  expect_error(make_folds("2024-01-01", "2024-01-05", 10, 5, 2), "not enough days")
})

test_that("threshold pick takes the best sharpe and the wider band on a tie", {
  expect_equal(pick_threshold(data.table(threshold = c(0, 1, Inf), train_sharpe = c(1, 2, 0))), 1)
  expect_equal(pick_threshold(data.table(threshold = c(0, 1), train_sharpe = c(2, 2))), 1)
  expect_equal(pick_threshold(data.table(threshold = c(0, Inf), train_sharpe = c(-1, 0))), Inf)
  expect_equal(pick_threshold(data.table(threshold = 1, train_sharpe = NA_real_)), Inf)
})

test_that("changing test prices leaves the chosen threshold and positions alone", {
  # synthetic noise with a planted edge
  set.seed(1)
  table <- flat_prices("2024-01-01", 30)
  table[, signal := rnorm(.N, sd = 3)][, rt := dam - signal + rnorm(.N)]
  folds <- make_folds("2024-01-01", "2024-01-30", 15, 13, 2)
  a <- run_walkforward(table, folds, c(0, 1, Inf), 1, 0.4)
  flipped <- copy(table)[delivery_date >= folds$test_start[1], rt := dam + signal]
  b <- run_walkforward(flipped, folds, c(0, 1, Inf), 1, 0.4)
  expect_equal(a$trials, b$trials)
  expect_equal(a$positions$position_mw, b$positions$position_mw)
  # the planted edge should pay out of sample
  expect_gt(sum(daily_pnl(a$positions, a$positions$position_mw, 0.4)$pnl), 0)
})

test_that("a losing signal ends up flat", {
  table <- flat_prices("2024-01-01", 30)
  # signal always points the wrong way and size varies by day
  table[, signal := 1 + as.integer(delivery_date) %% 3][, rt := dam + signal]
  folds <- make_folds("2024-01-01", "2024-01-30", 15, 13, 2)
  out <- run_walkforward(table, folds, c(0, 1, Inf), 1, 0.4)
  expect_true(all(out$positions$position_mw == 0))
})
