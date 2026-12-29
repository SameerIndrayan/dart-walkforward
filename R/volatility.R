# how much dart moved around lately for each zone and hour in dollars per mwh
build_volatility <- function(prices, window, deadline_hour, sql_path = "sql/volatility.sql") {
  build_signal_table(prices, window, deadline_hour, sql_path)
}

# flat wherever the recent swings were above the cutoff
stand_aside <- function(position, volatility, cutoff) {
  # an infinite cutoff is no filter at all
  if (!is.finite(cutoff)) return(position)
  # unknown volatility is treated like too much of it
  position[is.na(volatility) | volatility > cutoff] <- 0
  position
}

# turn the share of training hours to keep into a dollar cutoff
training_cutoff <- function(volatility, quantile) {
  # keeping everything means no cutoff even if test days are wilder than training
  if (quantile == 1) return(Inf)
  known <- volatility[!is.na(volatility)]
  if (length(known) == 0) return(Inf)
  # type 1 gives a volatility that really happened and not one in between
  stats::quantile(known, quantile, type = 1, names = FALSE)
}

score_cutoffs <- function(train, threshold, quantiles, position_mw, cost_per_mwh) {
  unfiltered <- signal_to_position(train$signal, threshold, position_mw)
  data.table::rbindlist(lapply(quantiles, function(q) {
    cutoff <- training_cutoff(train$volatility, q)
    daily <- daily_pnl(train, stand_aside(unfiltered, train$volatility, cutoff), cost_per_mwh)
    data.table::data.table(
      threshold = threshold, train_sharpe = annualised_sharpe(daily$pnl), cutoff_quantile = q, cutoff = cutoff
    )
  }))
}

pick_cutoff <- function(scores) {
  # on a tie filter less so the filter is only used when it helped in training
  best <- scores[!is.na(train_sharpe)][order(-train_sharpe, -cutoff_quantile)]
  # nothing scored means no filter
  if (nrow(best) == 0) return(1)
  best$cutoff_quantile[1]
}

filtered_name <- function(name) paste0(name, "_filtered")

# keeps the thresholds of a finished backtest so any difference comes from the filter
filter_signal <- function(table, volatility, run, folds, quantiles, position_mw, cost_per_mwh) {
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  # looked up in table order since every strategy must keep the same row order
  found <- volatility[table, on = key, which = TRUE]
  if (anyNA(found) || length(found) != nrow(table)) stop("volatility does not match the signal row for row")
  recent <- volatility$volatility[found]
  table <- data.table::copy(table)[, volatility := recent]
  thresholds <- unique(run$positions[, .(fold, threshold)])
  runs <- lapply(seq_len(nrow(folds)), function(i) {
    f <- folds[i]
    train <- table[delivery_date >= f$train_start & delivery_date <= f$train_end]
    test <- table[delivery_date >= f$test_start & delivery_date <= f$test_end]
    band <- thresholds[fold == f$fold, threshold]
    scores <- score_cutoffs(train, band, quantiles, position_mw, cost_per_mwh)
    best <- pick_cutoff(scores)
    scores[, `:=`(fold = f$fold, chosen = cutoff_quantile == best)]
    # test rows only ever see the dollar cutoff worked out on train rows
    limit <- training_cutoff(train$volatility, best)
    positions <- stand_aside(signal_to_position(test$signal, band, position_mw), test$volatility, limit)
    test[, `:=`(fold = f$fold, threshold = band, cutoff = limit, position_mw = positions)]
    list(trials = scores, positions = test)
  })
  out <- list(trials = stack_runs(runs, "trials"), positions = stack_runs(runs, "positions"))
  name <- filtered_name(table$strategy[1])
  out$trials[, strategy := name]
  out$positions[, strategy := name]
  data.table::setcolorder(out$trials, "strategy")
  out
}
