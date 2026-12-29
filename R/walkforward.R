make_folds <- function(first_day, last_day, train_days, test_days, embargo_days) {
  # day d is bid on the morning of d minus 1 so known results stop at d minus 2
  if (embargo_days < 1) stop("embargo must be at least one day")
  first_day <- as.Date(first_day)
  last_day <- as.Date(last_day)
  first_test <- first_day + train_days + embargo_days
  if (first_test > last_day) stop("not enough days for one fold")
  test_start <- seq(first_test, last_day, by = test_days)
  data.table::data.table(
    fold = seq_along(test_start),
    train_start = test_start - embargo_days - train_days,
    train_end = test_start - embargo_days - 1L,
    test_start = test_start,
    # last fold can be short
    test_end = pmin(test_start + test_days - 1L, last_day)
  )
}

fold_rows <- function(table, f) {
  # a fitted signal has its own rows for each fold and a plain one shares them
  if ("fold" %in% names(table)) table <- table[fold == f$fold]
  list(
    train = table[delivery_date >= f$train_start & delivery_date <= f$train_end],
    test = table[delivery_date >= f$test_start & delivery_date <= f$test_end]
  )
}

score_thresholds <- function(train, thresholds, position_mw, cost_per_mwh) {
  data.table::rbindlist(lapply(thresholds, function(th) {
    position <- signal_to_position(train$signal, th, position_mw)
    daily <- daily_pnl(train, position, cost_per_mwh)
    data.table::data.table(threshold = th, train_sharpe = annualised_sharpe(daily$pnl))
  }))
}

pick_threshold <- function(scores) {
  # on a tie take the wider band since it trades less
  best <- scores[!is.na(train_sharpe)][order(-train_sharpe, -threshold)]
  # nothing scored means stay flat
  if (nrow(best) == 0) return(Inf)
  best$threshold[1]
}

run_walkforward <- function(table, folds, thresholds, position_mw, cost_per_mwh) {
  runs <- lapply(seq_len(nrow(folds)), function(i) {
    f <- folds[i]
    rows <- fold_rows(table, f)
    train <- rows$train
    test <- rows$test
    scores <- score_thresholds(train, thresholds, position_mw, cost_per_mwh)
    best <- pick_threshold(scores)
    scores[, `:=`(fold = f$fold, chosen = threshold == best)]
    # test rows only ever see the threshold picked on train rows
    positions <- signal_to_position(test$signal, best, position_mw)
    test[, `:=`(fold = f$fold, threshold = best, position_mw = positions)]
    list(trials = scores, positions = test)
  })
  list(
    trials = data.table::rbindlist(lapply(runs, `[[`, "trials")),
    positions = data.table::rbindlist(lapply(runs, `[[`, "positions"))
  )
}
