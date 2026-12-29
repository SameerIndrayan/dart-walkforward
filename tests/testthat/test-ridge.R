features_for <- function(prices, lookback = 3, min_days = 2, days_back = 2) {
  settings <- list(lookback_days = lookback, min_days = min_days, days_back = days_back)
  build_ridge_features(prices, settings, 5, repo_path("sql", "ridge_features.sql"))
}

# four rows where only the first column matters and the second is unrelated to it
square_x <- cbind(a = c(10, 10, 30, 30), b = c(0, 1, 0, 1))
square_y <- c(1, 1, 5, 5)

test_that("price features are the right known days", {
  prices <- flat_prices("2024-06-01", 6)[, load_mw := 1000]
  # june 1 to 6 with the last two not known when june 6 is bid
  prices[, dam := rt + c(1, 2, 4, 9, 500, -500)[mday(delivery_date)]]
  f <- features_for(prices, days_back = 4)[delivery_date == as.Date("2024-06-06")]
  # newest known is june 4
  expect_equal(unique(f$dart_latest), 9)
  # four days back is june 2
  expect_equal(unique(f$dart_last_week), 2)
  # june 2 3 4 are 2 4 9
  expect_equal(unique(f$dart_mean), 5)
  expect_equal(nrow(f), 24)
})

test_that("load features are percent moves worked by hand", {
  prices <- flat_prices("2024-06-01", 5)
  # loads each day could see at its own bid
  prices[, load_mw := c(700, 800, 1000, 1200, 1100)[mday(delivery_date)]]
  f <- features_for(prices)[delivery_date == as.Date("2024-06-05")]
  # 1100 against 1000 two days back
  expect_equal(unique(f$load_change), 10)
  # june 1 to 4 average 925 and the forecast for june 4 was already out
  expect_equal(unique(f$load_vs_usual), 100 * 175 / 925)
})

test_that("two of the features are the same numbers the simple signals use", {
  prices <- sample_prices()
  loads <- bid_forecasts_for(prices[, .(delivery_date, hour_local, occurrence, zone)], sample_forecasts())
  specs <- sample_specs()
  built <- lapply(specs, function(spec) build_signal(spec, signal_input(spec, prices, loads), 5, repo_path(spec$sql)))
  expect_equal(built$ridge$dart_mean, built$lagged_dart$signal)
  expect_equal(built$ridge$dart_last_week, built$same_hour_last_week$signal)
  # that signal flips the sign so more load means buy
  expect_equal(built$ridge$load_change, -built$forecast_change$signal)
})

test_that("both 1 am rows in november get features and count as one past day", {
  prices <- flat_prices("2024-11-01", 5)[, load_mw := 1000]
  prices[delivery_date == as.Date("2024-11-03") & hour_local == 1L, dam := c(32, 36)]
  f <- features_for(prices)[hour_local == 1L]
  expect_equal(f[delivery_date == as.Date("2024-11-03"), .N], 2)
  # 2 and 6 average to 4 two days later
  expect_equal(f[delivery_date == as.Date("2024-11-05"), dart_latest], 4)
  # days with 0 0 4
  expect_equal(f[delivery_date == as.Date("2024-11-05"), dart_mean], 4 / 3)
})

test_that("features do not depend on row order", {
  prices <- sample_prices()[, load_mw := 1000 + hour_local * 3.7 + mday(delivery_date) * 1.1]
  set.seed(9)
  expect_identical(features_for(prices[sample(.N)], 7, 3, 7), features_for(prices, 7, 3, 7))
})

test_that("calendar features match the clock", {
  # june 1 2024 was a saturday and june 3 a monday
  f <- add_calendar(flat_prices("2024-06-01", 3))
  expect_equal(f[hour_local == 0L, weekend], c(1, 1, 0))
  six <- f[hour_local == 6L][1]
  # a quarter of the way round the day and half way round the half day
  expect_equal(c(six$hour_sin, six$hour_cos, six$half_day_sin, six$half_day_cos), c(1, 0, 0, -1))
})

test_that("the training window splits like a hand drawn calendar", {
  fold <- make_folds("2024-01-01", "2024-01-20", 10, 5, 2)[1]
  # train is jan 1 to 10 so validate 7 to 10 then skip 5 and 6 and fit on 1 to 4
  days <- split_training(fold, 4)
  expect_equal(days, list(
    fit_start = as.Date("2024-01-01"), fit_end = as.Date("2024-01-04"),
    valid_start = as.Date("2024-01-07"), valid_end = as.Date("2024-01-10")
  ))
  expect_equal(split_training(fold, 7)$fit_end, as.Date("2024-01-01"))
  expect_error(split_training(fold, 8), "no training days left")
})

test_that("the scaler uses the mean and spread of its own rows", {
  s <- fit_scaler(cbind(a = c(1, 2, 3), b = c(7, 7, 7)))
  expect_equal(unname(s$centre), c(2, 7))
  # squared gaps 1 0 1 over 3 and a flat column keeps 1
  expect_equal(unname(s$spread), c(sqrt(2 / 3), 1))
  # a new row is moved by the old numbers and not its own
  expect_equal(unname(apply_scaler(cbind(a = 6, b = 9), s)), cbind(4 / sqrt(2 / 3), 2))
})

test_that("ridge matches a fit worked by hand", {
  fit <- fit_ridge(square_x, square_y, c(1, 3), seed = 1)
  # scaled both are -1 or 1 and line up perfectly so the weight is 1 / (1 + lambda)
  expect_equal(as.matrix(fit$model$beta)["a", ], c(s0 = 1 / 4, s1 = 1 / 2))
  expect_equal(unname(as.matrix(fit$model$beta)["b", ]), c(0, 0))
  # mean 3 and spread 2 so at 30 it says 3 + 2 / 4 then 3 + 2 / 2
  # 40 is two spreads out so twice as far
  expect_equal(predict_ridge(fit, cbind(a = c(30, 40), b = 0)), rbind(c(3.5, 4), c(4, 5)))
})

test_that("ridge matches the textbook formula when features overlap", {
  set.seed(2)
  a <- rnorm(50)
  x <- cbind(a = a, b = a + rnorm(50, sd = 0.3), c = rnorm(50, sd = 20))
  y <- 4 * a + rnorm(50) + 10
  fit <- fit_ridge(x, y, c(0.1, 1), seed = 1)
  z <- apply_scaler(x, fit_scaler(x))
  v <- (y - mean(y)) / sqrt(mean((y - mean(y))^2))
  # inverse of xx over n plus lambda on the diagonal times xy over n
  by_hand <- solve(crossprod(z) / 50 + diag(0.1, 3), crossprod(z, v) / 50)
  expect_equal(as.numeric(fit$model$beta[, 2]), as.numeric(by_hand), tolerance = 1e-6)
})

test_that("lambda pick takes the smallest miss and shrinks more on a tie", {
  scores <- function(rmse) data.table(lambda = c(10, 1, 0.1), valid_rmse = rmse)
  expect_equal(pick_lambda(scores(c(3, 2, 4))), 1)
  expect_equal(pick_lambda(scores(c(2, 2, 4))), 10)
})

# noise features and a dart that follows two of them with known weights
planted_table <- function(weights = c(6, -4), noise = 3, seed = 11) {
  set.seed(seed)
  table <- flat_prices("2024-01-01", 60)
  for (name in ridge_features()) table[, (name) := rnorm(.N)]
  table[, rt := dam - 1 - weights[1] * dart_mean - weights[2] * load_change - rnorm(.N, sd = noise)]
  table[, strategy := "ridge"][]
}
planted_settings <- list(validate_days = 10, seed = 5, lambdas = c(0.001, 0.1, 10, 1000))
planted_folds <- make_folds("2024-01-01", "2024-02-29", 40, 9, 2)

test_that("a planted signal is recovered", {
  out <- fit_ridge_signal(planted_table(), planted_folds, planted_settings)
  best <- out$fits[chosen == TRUE]
  expect_equal(nrow(best), nrow(planted_folds))
  # real signal so it should barely shrink
  expect_true(all(best$lambda == 0.001))
  # features have spread close to 1 so the weights are the planted dollars
  expect_true(all(abs(best$dart_mean - 6) < 0.5))
  expect_true(all(abs(best$load_change + 4) < 0.5))
  others <- setdiff(ridge_features(), c("dart_mean", "load_change"))
  expect_lt(max(abs(as.matrix(best[, others, with = FALSE]))), 0.5)
})

test_that("two planted features together beat either one out of sample", {
  table <- planted_table()
  both <- fit_ridge_signal(table, planted_folds, planted_settings)$table
  pnl <- function(t) {
    run <- run_walkforward(t, planted_folds, c(0, 1, Inf), 1, 0.4)
    sum(daily_pnl(run$positions, run$positions$position_mw, 0.4)$pnl)
  }
  combined <- pnl(both)
  expect_gt(combined, 0)
  expect_gt(combined, pnl(copy(table)[, signal := 6 * dart_mean]))
  expect_gt(combined, pnl(copy(table)[, signal := -4 * load_change]))
})

test_that("pure noise is shrunk to the average", {
  out <- fit_ridge_signal(planted_table(weights = c(0, 0)), planted_folds, planted_settings)
  best <- out$fits[chosen == TRUE]
  expect_true(all(best$lambda >= 10))
  # planted average is 1 and nothing else is left
  expect_true(all(abs(out$table$signal - 1) < 0.5))
})

test_that("a signal planted in real march loads survives the whole path", {
  prices <- sample_prices()
  loads <- bid_forecasts_for(prices[, .(delivery_date, hour_local, occurrence, zone)], sample_forecasts())
  spec <- sample_specs()$ridge
  change <- build_signal(spec, signal_input(spec, prices, loads), 5, repo_path(spec$sql))
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  prices[change, on = key, load_change := i.load_change]
  # real time drops two dollars for each percent of extra load plus some noise
  set.seed(12)
  prices[, rt := dam - 2 * fcoalesce(load_change, 0) - rnorm(.N)][, load_change := NULL]
  table <- build_signal(spec, signal_input(spec, prices, loads), 5, repo_path(spec$sql))
  folds <- make_folds("2024-03-01", "2024-03-31", 20, 9, 2)
  out <- fit_signal(spec, table, folds)
  test <- out$table[delivery_date >= folds$test_start & !is.na(signal)]
  expect_gt(nrow(test), 400)
  expect_gt(cor(test$signal, test$dam - test$rt), 0.9)
})

test_that("only fit rows set the scaling and the weights", {
  table <- planted_table()
  fold <- planted_folds[1]
  days <- split_training(fold, 10)
  fold_test_start <- fold$test_start
  before <- ridge_fold(table, fold, planted_settings)
  weights <- function(out) out$fits[, ridge_features(), with = FALSE]

  # test rows far away in every feature and price
  later <- copy(table)[delivery_date > fold$train_end, (ridge_features()) := lapply(.SD, function(v) v * 50 + 900), .SDcols = ridge_features()]
  later[delivery_date > fold$train_end, rt := rt + 1000]
  after <- ridge_fold(later, fold, planted_settings)
  expect_identical(after$fits, before$fits)
  valid <- function(out) out$table[delivery_date < fold_test_start, signal]
  expect_identical(valid(after), valid(before))

  # validation rows may change which lambda wins but never the weights
  middle <- copy(table)[delivery_date > days$fit_end & delivery_date <= fold$train_end, dart_mean := dart_mean * 50 + 900]
  expect_identical(weights(ridge_fold(middle, fold, planted_settings)), weights(before))

  # without this the checks above could pass on a model that ignores its rows
  # shuffled since a plain doubling would be scaled straight back
  early <- copy(table)[delivery_date <= days$fit_end, dart_mean := rev(dart_mean)]
  expect_false(isTRUE(all.equal(weights(ridge_fold(early, fold, planted_settings)), weights(before))))
})

test_that("the gap days and the days being fit never get a signal", {
  out <- fit_ridge_signal(planted_table(), planted_folds, planted_settings)$table
  for (i in planted_folds$fold) {
    f <- planted_folds[i]
    days <- split_training(f, 10)
    shown <- unique(out[fold == i, delivery_date])
    expect_equal(shown, c(seq(days$valid_start, days$valid_end, by = "day"), seq(f$test_start, f$test_end, by = "day")))
  }
})

test_that("the same seed setting gives the same fit whatever ran before", {
  table <- planted_table()
  set.seed(1)
  a <- fit_ridge_signal(table, planted_folds, planted_settings)
  after_a <- runif(1)
  set.seed(2)
  b <- fit_ridge_signal(table, planted_folds, planted_settings)
  expect_identical(a, b)
  # the fixed seed was really set so the next draw matches too
  expect_identical(runif(1), after_a)
})

test_that("a missing feature means no trade and no history means no model", {
  table <- planted_table()
  day <- planted_folds$test_start[1]
  table[delivery_date == day & hour_local == 3L, load_change := NA]
  out <- ridge_fold(table, planted_folds[1], planted_settings)$table
  expect_equal(out[delivery_date >= day & is.na(signal), .(delivery_date, hour_local)], data.table(delivery_date = day, hour_local = 3L))
  table[delivery_date < day, dart_mean := NA]
  empty <- ridge_fold(table, planted_folds[1], planted_settings)
  expect_null(empty$fits)
  expect_true(all(is.na(empty$table$signal)))
})
