test_that("four hour example matches the hand calculation", {
  dam <- c(40, 40, 25, 30)
  rt <- c(30, 55, 35, 30)
  # sell sell buy flat
  position <- c(1, 1, -1, 0)
  # gross is 10 then -15 then 10 then 0 and each traded hour pays 0.50
  expect_equal(hourly_pnl(position, dam, rt, 0.5), c(9.5, -15.5, 9.5, 0))
})

test_that("two megawatts doubles both the gain and the cost", {
  expect_equal(hourly_pnl(-2, 25, 35, 0.5), 19)
})

test_that("signal sign and dead band set the position", {
  expect_equal(signal_to_position(c(3, -3, 1, -0.5, NA), 1), c(1, -1, 0, 0, 0))
  expect_equal(signal_to_position(c(3, -300), Inf), c(0, 0))
  expect_equal(signal_to_position(c(3, 0), 0, 5), c(5, 0))
})

test_that("daily totals keep flat days as zero", {
  table <- data.table(
    delivery_date = as.Date(c("2024-06-01", "2024-06-01", "2024-06-02")),
    dam = c(40, 25, 50), rt = c(30, 35, 10)
  )
  out <- daily_pnl(table, c(1, -1, 0), 0.5)
  expect_equal(out$pnl, c(19, 0))
  expect_equal(out$mwh, c(2, 0))
})
