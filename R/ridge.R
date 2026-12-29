ridge_features <- function() {
  c(
    "dart_latest", "dart_last_week", "dart_mean",
    "load_change", "load_vs_usual",
    "hour_sin", "hour_cos", "half_day_sin", "half_day_cos", "weekend"
  )
}

# everything the model may look at for each zone and hour as known at bid time
build_ridge_features <- function(prices, settings, deadline_hour, sql_path) {
  out <- build_signal_table(prices, settings[c("lookback_days", "min_days", "days_back")], deadline_hour, sql_path)
  add_calendar(out)
}

add_calendar <- function(table) {
  # a circle so 11 pm sits next to midnight
  angle <- 2 * pi * table$hour_local / 24
  # the second pair turns twice a day which allows a morning and an evening peak
  table[, `:=`(hour_sin = sin(angle), hour_cos = cos(angle), half_day_sin = sin(2 * angle), half_day_cos = cos(2 * angle))]
  # wday is 1 on sunday and 7 on saturday
  table[, weekend := as.numeric(data.table::wday(delivery_date) %in% c(1L, 7L))]
  table[]
}

# cut one training window into days to fit on and later days to judge lambda on
split_training <- function(fold, validate_days) {
  # same gap as before the test days since the first validation bid has the same blind spot
  gap <- as.integer(fold$test_start - fold$train_end) - 1L
  valid_start <- fold$train_end - validate_days + 1L
  fit_end <- valid_start - gap - 1L
  if (fit_end < fold$train_start) stop("no training days left to fit on after the validation days")
  list(fit_start = fold$train_start, fit_end = fit_end, valid_start = valid_start, valid_end = fold$train_end)
}

# centre and spread from the rows given here and nowhere else
fit_scaler <- function(x) {
  centre <- colMeans(x)
  # divide by n like glmnet does
  spread <- sqrt(colMeans(sweep(x, 2, centre)^2))
  # a column that never moves becomes zeros and not a division by zero
  spread[spread == 0] <- 1
  list(centre = centre, spread = spread)
}

apply_scaler <- function(x, scaler) sweep(sweep(x, 2, scaler$centre), 2, scaler$spread, "/")

fit_ridge <- function(x, y, lambdas, seed) {
  scaler <- fit_scaler(x)
  # y gets the same treatment so a lambda means the same thing in calm and wild months
  target <- fit_scaler(cbind(y))
  # nothing in this fit is random today but a later change should not make it so quietly
  set.seed(seed)
  model <- glmnet::glmnet(
    apply_scaler(x, scaler), (y - target$centre) / target$spread,
    # alpha 0 is ridge
    alpha = 0,
    # glmnet wants them from large to small
    lambda = sort(lambdas, decreasing = TRUE),
    # already scaled above from these same rows
    standardize = FALSE,
    # tight enough to match the exact formula
    control = list(thresh = 1e-14)
  )
  list(model = model, scaler = scaler, target = target)
}

# one column of dollar forecasts per lambda from large to small
predict_ridge <- function(fit, x) {
  scaled <- stats::predict(fit$model, apply_scaler(x, fit$scaler))
  unname(scaled * fit$target$spread + fit$target$centre)
}

pick_lambda <- function(scores) {
  # on a tie shrink more
  scores[order(valid_rmse, -lambda)]$lambda[1]
}

# fit choose lambda and forecast for one fold
ridge_fold <- function(table, fold, settings) {
  features <- ridge_features()
  days <- split_training(fold, settings$validate_days)
  usable <- stats::complete.cases(table[, features, with = FALSE])
  between <- function(from, to) table$delivery_date >= from & table$delivery_date <= to
  as_x <- function(rows) as.matrix(table[rows, features, with = FALSE])
  dart <- table$dam - table$rt
  fit_rows <- which(usable & between(days$fit_start, days$fit_end))
  valid_rows <- which(usable & between(days$valid_start, days$valid_end))
  # fit days are left out since the model has already seen their answers
  shown <- which(between(days$valid_start, days$valid_end) | between(fold$test_start, fold$test_end))
  out <- table[shown, c("strategy", "delivery_date", "hour_local", "occurrence", "zone", "dam", "rt"), with = FALSE]
  out[, `:=`(signal = NA_real_, fold = fold$fold)]
  # too early in the data to have features so there is no signal and no trade
  if (length(fit_rows) == 0 || length(valid_rows) == 0) return(list(table = out, fits = NULL))

  fit <- fit_ridge(as_x(fit_rows), dart[fit_rows], settings$lambdas, settings$seed)
  lambdas <- fit$model$lambda
  misses <- predict_ridge(fit, as_x(valid_rows)) - dart[valid_rows]
  scores <- data.table::data.table(fold = fold$fold, lambda = lambdas, valid_rmse = sqrt(colMeans(misses^2)))
  best <- pick_lambda(scores)
  scores[, chosen := lambda == best]
  # weights in dollars for a move of one standard deviation
  weights <- t(as.matrix(fit$model$beta)) * fit$target$spread
  scores <- cbind(scores, data.table::as.data.table(weights))

  # a row missing any feature stays without a signal
  ready <- usable[shown]
  forecast <- predict_ridge(fit, as_x(shown[ready]))[, match(best, lambdas)]
  out[ready, signal := forecast]
  list(table = out, fits = scores)
}

# a new model in every fold so the rows carry the fold they belong to
fit_ridge_signal <- function(table, folds, settings) {
  runs <- lapply(seq_len(nrow(folds)), function(i) ridge_fold(table, folds[i], settings))
  list(table = stack_runs(runs, "table"), fits = stack_runs(runs, "fits"))
}
