# cuts the test days into runs of neighbouring days
day_blocks <- function(days, blocks) {
  if (days < blocks) stop(days, " test days are too few for ", blocks, " blocks")
  # sizes differ by one day at most so no day is thrown away
  sort(rep_len(seq_len(blocks), days))
}

# one row per setup and one column per half with the blocks of each half in picks
score_halves <- function(pnl, block, picks) {
  scores <- apply(picks, 2, function(half) apply(pnl[block %in% half, , drop = FALSE], 2, annualised_sharpe))
  # apply drops the setup side when there is only one
  matrix(scores, nrow = ncol(pnl))
}

# every way to pick a winner on half of the blocks and look at it on the other half
cscv_splits <- function(pnl, blocks) {
  if (ncol(pnl) < 2) stop("there is nothing to pick from with fewer than two setups")
  picks <- utils::combn(blocks, blocks / 2)
  scores <- score_halves(pnl, day_blocks(nrow(pnl), blocks), picks)
  splits <- ncol(picks)
  data.table::rbindlist(lapply(seq_len(splits), function(i) {
    inside <- scores[, i]
    # combn is in order so the blocks left out of the first half are the last one and so on
    outside <- scores[, splits + 1 - i]
    in_blocks <- paste(picks[, i], collapse = "|")
    # ranking around a missing sharpe would quietly drop a setup
    if (anyNA(scores[, c(i, splits + 1 - i)])) {
      return(data.table::data.table(
        in_blocks = in_blocks, winner = NA_character_, in_sharpe = NA_real_,
        out_sharpe = NA_real_, out_rank = NA_real_, below_median = NA
      ))
    }
    best <- which(inside == max(inside))
    # 1 is the worst and setups with the same score share the average rank
    rank <- rank(outside)[best]
    data.table::data.table(
      in_blocks = in_blocks,
      # the name is only a label so the first of a tie will do
      winner = colnames(pnl)[best[1]],
      in_sharpe = inside[best[1]],
      # tied winners count as their average and not as whichever comes first
      out_sharpe = mean(outside[best]),
      out_rank = mean(rank),
      # exactly on the median counts as a miss like in the paper
      below_median = mean(rank) <= (ncol(pnl) + 1) / 2
    )
  }))
}

# daily profit of every logged setup with one row per setup and day
trial_daily <- function(trials, run, filtered, position_mw, cost_per_mwh) {
  books <- lapply(seq_len(nrow(trials)), function(i) {
    position <- trial_positions(trials$threshold[i], trials$cutoff[i], run, filtered, position_mw)
    daily_pnl(run$positions, position, cost_per_mwh)
  })
  data.table::rbindlist(stats::setNames(books, trials$config_hash), idcol = "strategy")
}

overfit_splits <- function(trial_days, blocks) cscv_splits(strategy_matrix(trial_days, "pnl"), blocks)

# one row that sums up all the splits
overfit_summary <- function(splits, trial_days, log, blocks) {
  days <- range(trial_days$delivery_date)
  data.table::data.table(
    test_start = days[1], test_end = days[2],
    test_days = data.table::uniqueN(trial_days$delivery_date),
    blocks = blocks, splits = nrow(splits),
    trials = data.table::uniqueN(trial_days$strategy),
    # the log has no daily profits so setups from older settings are counted here but not in the splits
    logged_trials = count_trials(study_trials(log, days[1], days[2])),
    # the probability of backtest overfitting
    pbo = mean(splits$below_median),
    winner_in_sharpe = mean(splits$in_sharpe),
    winner_out_sharpe = mean(splits$out_sharpe),
    # beating the median is not the same as making money
    winner_loses = mean(splits$out_sharpe < 0)
  )
}
