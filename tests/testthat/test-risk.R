test_that("sharpe matches a hand worked series", {
  # mean 2 and sample sd 1 so the ratio is 2 times sqrt 365
  expect_equal(annualised_sharpe(c(1, 2, 3)), 2 * sqrt(365))
  expect_equal(annualised_sharpe(c(0, 0, 0)), 0)
  # a constant gain has no spread so the ratio means nothing
  expect_true(is.na(annualised_sharpe(c(5, 5))))
})

test_that("drawdown runs from the peak and counts a losing start", {
  # equity goes 5 2 -2 8 3 so the worst drop is 5 to -2
  expect_equal(max_drawdown(c(5, -3, -4, 10, -5)), 7)
  expect_equal(max_drawdown(c(-4, 1)), 4)
  expect_equal(max_drawdown(c(1, 2)), 0)
})

test_that("expected shortfall averages the worst five percent", {
  # twenty days gives one tail day and forty gives two
  expect_equal(expected_shortfall(c(-10, 1:19)), 10)
  expect_equal(expected_shortfall(c(-10, -6, 1:38)), 8)
  # twenty one days rounds the tail up to two
  expect_equal(expected_shortfall(c(-10, -6, 1:19)), 8)
})

test_that("summary only counts traded days in the hit rate", {
  daily <- data.table(delivery_date = as.Date("2024-06-01") + 0:3, pnl = c(6, -2, 0, 2), mwh = c(2, 1, 0, 1))
  s <- risk_summary(daily)
  expect_equal(s$days, 4)
  expect_equal(s$days_traded, 3)
  expect_equal(s$net_per_mwh, 1.5)
  expect_equal(s$hit_rate, 2 / 3)
  expect_equal(s$max_drawdown, 2)
})
