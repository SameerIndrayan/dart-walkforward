# one row per day for each named strategy
daily_for <- function(pnl, mwh = lapply(pnl, function(x) rep(1, length(x)))) {
  rbindlist(lapply(names(pnl), function(name) {
    data.table(
      strategy = name, delivery_date = as.Date("2024-06-01") + seq_along(pnl[[name]]) - 1L,
      pnl = pnl[[name]], mwh = mwh[[name]]
    )
  }))
}

boot_settings <- function(block_days = 1, resamples = 200, level = 0.95, seed = 5) {
  list(block_days = block_days, resamples = resamples, level = level, seed = seed)
}

test_that("blocks are neighbouring days that wrap round and get cut to length", {
  # 4 5 then back to 1 and then 2 3 with the last 4 cut off
  expect_equal(block_days_picked(c(4L, 2L), 3, 5), c(4, 5, 1, 2, 3))
  picked <- draw_block_days(days = 10, block_days = 5, resamples = 300, seed = 5)
  expect_equal(dim(picked), c(10, 300))
  # inside a block the next day always follows
  steps <- (picked[-1, ] - picked[-10, ]) %% 10
  expect_true(all(steps[-5, ] == 1))
  # but not from one block to the next
  expect_false(all(steps[5, ] == 1))
  # the first and last day are not left out of the draw
  expect_setequal(picked[1, ], 1:10)
})

test_that("a block as long as the study gives back the plain numbers", {
  daily <- daily_for(
    list(signal = c(4, 0, 2), always_sell = c(1, -1, 3), random = c(1, 2, 3)),
    list(signal = c(2, 0, 1), always_sell = c(1, 1, 1), random = c(1, 1, 1))
  )
  out <- bootstrap_intervals(daily, boot_settings(block_days = 3))
  # each resample is the same three days started elsewhere so nothing can move
  # signal has mean 2 and sd 2 then always sell mean 1 and sd 2 and random mean 2 and sd 1
  sharpe <- c(1, 0.5, 2) * sqrt(365)
  expect_equal(out$sharpe_low, sharpe)
  expect_equal(out$sharpe_high, sharpe)
  # 6 dollars on 3 mwh then 3 on 3 and 6 on 3
  expect_equal(out$net_per_mwh_low, c(2, 1, 2))
  expect_equal(out$net_per_mwh_high, c(2, 1, 2))
  for (end in c("", "_low", "_high")) {
    expect_equal(out[[paste0("sharpe_minus_always_sell", end)]], c(0.5, 0, 1.5) * sqrt(365))
    expect_equal(out[[paste0("sharpe_minus_random", end)]], c(-1, -1.5, 0) * sqrt(365))
    expect_equal(out[[paste0("net_per_mwh_minus_always_sell", end)]], c(1, 0, 1))
    expect_equal(out[[paste0("net_per_mwh_minus_random", end)]], c(0, -1, 0))
  }
})

test_that("the same profit every day has no spread to resample", {
  daily <- daily_for(list(signal = rep(2, 6), always_sell = rep(0.5, 6), random = rep(-1, 6)))
  out <- bootstrap_intervals(daily, boot_settings(block_days = 2))
  expect_equal(out$net_per_mwh_low, c(2, 0.5, -1))
  expect_equal(out$net_per_mwh_high, c(2, 0.5, -1))
  expect_equal(out$net_per_mwh_minus_random_low, c(3, 1.5, 0))
  # sharpe would divide by zero
  expect_true(all(is.na(out$sharpe_low)))
})

test_that("two days can be worked out by listing every draw", {
  # the draws are 1 1 and 1 3 and 3 1 and 3 3 so the mean is 1 or 2 or 2 or 3
  daily <- daily_for(list(signal = c(1, 3), always_sell = c(3, 1), random = c(0, 2)))
  wide <- bootstrap_intervals(daily, boot_settings(resamples = 2000))
  expect_equal(c(wide$net_per_mwh_low[1], wide$net_per_mwh_high[1]), c(1, 3))
  # half of the draws give 2 so the middle 40 percent is only that
  narrow <- bootstrap_intervals(daily, boot_settings(resamples = 2000, level = 0.4))
  expect_equal(c(narrow$net_per_mwh_low[1], narrow$net_per_mwh_high[1]), c(2, 2))
  # random is always one dollar behind on the same day so sharing days leaves no doubt
  expect_equal(c(wide$net_per_mwh_minus_random_low[1], wide$net_per_mwh_minus_random_high[1]), c(1, 1))
  # always sell is good when the signal is bad so the gap runs from 1 - 3 to 3 - 1
  expect_equal(c(wide$net_per_mwh_minus_always_sell_low[1], wide$net_per_mwh_minus_always_sell_high[1]), c(-2, 2))
})

test_that("the seed decides the intervals and nothing else does", {
  noise <- withr::with_seed(1, list(signal = rnorm(60), always_sell = rnorm(60), random = rnorm(60)))
  daily <- daily_for(noise)
  first <- bootstrap_intervals(daily, boot_settings(block_days = 7))
  # other random numbers drawn in between do not matter
  stats::runif(3)
  expect_identical(bootstrap_intervals(daily, boot_settings(block_days = 7)), first)
  other <- bootstrap_intervals(daily, boot_settings(block_days = 7, seed = 6))
  expect_false(isTRUE(all.equal(other$sharpe_low, first$sharpe_low)))
  # one more strategy does not change the days the others get
  more <- bootstrap_intervals(rbind(daily, daily[strategy == "signal"][, strategy := "copy"]), boot_settings(block_days = 7))
  expect_equal(more[strategy != "copy"], first)
})

test_that("blocks widen the interval when good and bad days come in runs", {
  # ten good days then ten bad ones over and over
  runs <- rep(rep(c(1, -1), each = 10), 10)
  daily <- daily_for(list(signal = runs, always_sell = runs, random = runs))
  width <- function(block_days) {
    out <- bootstrap_intervals(daily, boot_settings(block_days = block_days, resamples = 1000))
    out$net_per_mwh_high[1] - out$net_per_mwh_low[1]
  }
  # a block starting 0 to 9 days into a run averages 1 0.8 0.6 down to -0.8 with a mean square of 0.34
  # 20 of those have variance 0.34 / 20 and 200 single days have 1 / 200 so the width grows by sqrt(3.4)
  expect_equal(width(10) / width(1), sqrt(3.4), tolerance = 0.1)
})

test_that("a book that may not trade in a resample gets no interval per mwh", {
  daily <- daily_for(
    list(signal = c(5, 0, 0, 0), always_sell = c(1, 2, 3, 5), random = c(2, 1, 2, 1)),
    list(signal = c(1, 0, 0, 0), always_sell = rep(1, 4), random = rep(1, 4))
  )
  out <- bootstrap_intervals(daily, boot_settings())
  # the profit per mwh is known but some resamples miss its only trade
  expect_equal(out$net_per_mwh_minus_always_sell[1], 5 - 11 / 4)
  expect_true(is.na(out$net_per_mwh_low[1]))
  expect_true(is.na(out$net_per_mwh_minus_always_sell_high[1]))
  expect_false(anyNA(out[strategy != "signal", .(net_per_mwh_low, net_per_mwh_high)]))
})

test_that("days that cannot be paired or put in blocks are refused", {
  daily <- daily_for(list(signal = 1:5, always_sell = 1:5, random = 1:5))
  expect_error(bootstrap_intervals(daily[-1], boot_settings()), "same days")
  expect_error(bootstrap_intervals(daily[delivery_date != as.Date("2024-06-03")], boot_settings()), "consecutive")
  expect_error(bootstrap_intervals(daily, boot_settings(block_days = 6)), "does not fit")
})
