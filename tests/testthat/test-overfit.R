# a log with only the columns the correction reads
log_for <- function(sharpes, first, last, hashes = paste0("h", seq_along(sharpes))) {
  data.table(config_hash = hashes, test_start = as.character(first), test_end = as.character(last), test_sharpe = sharpes)
}

# many strategies over the same days with one column each
noise_study <- function(pnl) {
  dates <- as.Date("2024-01-01") + seq_len(nrow(pnl)) - 1L
  daily <- data.table(
    strategy = rep(paste0("s", seq_len(ncol(pnl))), each = nrow(pnl)),
    delivery_date = rep(dates, ncol(pnl)), pnl = as.vector(pnl)
  )
  log <- log_for(apply(pnl, 2, annualised_sharpe), min(dates), max(dates))
  out <- deflate_strategies(daily, log)
  # the one a careless person would report
  out[which.max(log$test_sharpe)]
}

test_that("skew and kurtosis match a hand worked series", {
  # 0 0 0 4 has gaps -1 -1 -1 3 so the mean square is 12/4 and the cube 24/4 and the fourth 84/4
  shape <- pnl_shape(c(0, 0, 0, 4))
  expect_equal(shape$skew, 6 / 3^1.5)
  expect_equal(shape$kurtosis, 21 / 9)
  # flipping the sign flips the skew only
  expect_equal(pnl_shape(c(0, 0, 0, -4)), list(skew = -6 / 3^1.5, kurtosis = 21 / 9))
  expect_true(is.na(pnl_shape(c(0, 0, 0))$skew))
})

test_that("both sharpe probabilities match a hand worked example", {
  dates <- as.Date("2024-06-01") + 0:3
  daily <- data.table(strategy = rep(c("a", "always_sell"), each = 4), delivery_date = rep(dates, 2), pnl = c(0, 0, 0, 4))
  # two tries with daily sharpes of 0.5 and 0.1
  out <- deflate_strategies(daily, log_for(c(0.5, 0.1) * sqrt(365), dates[1], dates[4]))
  # mean 1 and sd 2 so the daily sharpe is 0.5
  # noise is 1 - 1.1547 * 0.5 + (7/3 - 1) / 4 * 0.25 = 0.50598 and its root is 0.71133
  # 0.5 * sqrt(3) / 0.71133 = 1.2175 and a normal table gives 0.888
  expect_equal(out$prob_sharpe, c(0.8883, 0.8883), tolerance = 1e-4)
  # the two tries have sd 0.4 / sqrt(2) = 0.28284
  # with two tries the first normal point is 0 and the second is at 1 - 1 / 5.43656 = 0.81606 which is 0.9004
  # so luck alone gives 0.28284 * 0.57722 * 0.9004 = 0.1470 a day
  expect_equal(out$lucky_sharpe[1], 0.1470 * sqrt(365), tolerance = 1e-3)
  # (0.5 - 0.1470) * sqrt(3) / 0.71133 = 0.8595 and the table gives 0.805
  expect_equal(out$deflated_sharpe[1], 0.8050, tolerance = 1e-3)
  expect_equal(out$trials, c(2, NA))
  # a baseline was not picked so it only gets the first number
  expect_true(is.na(out$deflated_sharpe[2]))
})

test_that("the example in the deflated sharpe paper comes out the same", {
  # bailey and lopez de prado 2014 with a sharpe of 2.5 a year over 1250 days and 250 days a year
  bar <- lucky_sharpe(100, sqrt(0.5 / 250))
  expect_equal(bar, 0.1132, tolerance = 1e-3)
  expect_equal(probabilistic_sharpe(2.5 / sqrt(250), bar, 1250, -3, 10), 0.9004, tolerance = 1e-4)
})

test_that("more tries raise the bar and one try leaves it at zero", {
  expect_equal(lucky_sharpe(1, 0.05), 0)
  bars <- vapply(c(2, 10, 40, 1000), lucky_sharpe, numeric(1), spread = 0.05)
  expect_true(all(diff(bars) > 0))
  # the formula is close to the real average best of 40 draws
  set.seed(4)
  best <- replicate(20000, max(rnorm(40, sd = 0.05)))
  expect_equal(bars[3], mean(best), tolerance = 0.02)
  dates <- as.Date("2024-06-01") + 0:3
  daily <- data.table(strategy = "a", delivery_date = dates, pnl = c(0, 0, 0, 4))
  one <- deflate_strategies(daily, log_for(9, dates[1], dates[4]))
  expect_equal(one$deflated_sharpe, one$prob_sharpe)
})

test_that("pure noise tried many times gives nothing significant", {
  set.seed(20240101)
  # thirty studies that each try 100 strategies with no skill for 500 days
  best <- rbindlist(lapply(1:30, function(i) noise_study(matrix(rnorm(500 * 100), 500))))
  # without the correction every winner looks real
  expect_true(all(best$prob_sharpe > 0.95))
  # with it none does
  expect_true(all(best$deflated_sharpe < 0.95))
  # and they sit around a coin flip
  expect_equal(mean(best$deflated_sharpe), 0.5, tolerance = 0.2)
})

test_that("noise with fat tails is not significant and a real edge still is", {
  set.seed(7)
  noise <- matrix(rt(500 * 100, df = 4), 500)
  fat <- noise_study(noise)
  expect_gt(fat$kurtosis, 3)
  expect_gt(fat$prob_sharpe, 0.95)
  expect_lt(fat$deflated_sharpe, 0.95)
  # a third of a standard deviation a day added to one of the hundred
  noise[, 42] <- noise[, 42] + sd(noise) / 3
  found <- noise_study(noise)
  expect_equal(found$strategy, "s42")
  expect_gt(found$deflated_sharpe, 0.95)
})

test_that("only this study counts and a corrected row counts once", {
  first <- as.Date("2024-06-01")
  log <- rbind(
    log_for(c(1, 2, 3), first, first + 3),
    # same setup logged again after a fix
    log_for(5, first, first + 3, "h2"),
    log_for(9, first, first + 9, "other")
  )
  rows <- study_trials(log, first, first + 3)
  expect_equal(rows[order(config_hash), test_sharpe], c(1, 5, 3))
  expect_error(study_trials(log, first, first + 4), "no logged trials")
})

test_that("a book that never trades has no probability", {
  dates <- as.Date("2024-06-01") + 0:3
  daily <- data.table(strategy = "flat", delivery_date = dates, pnl = 0)
  out <- deflate_strategies(daily, log_for(c(0, 1), dates[1], dates[4]))
  expect_true(is.na(out$prob_sharpe) && is.na(out$deflated_sharpe))
  expect_equal(out$trials, 2)
})
