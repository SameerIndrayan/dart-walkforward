# an empty result is written as a word and not as NA
or_none <- function(value, shown) ifelse(is.na(value), "none", shown)

period_table <- function(folds, holdout_start, record = NULL) {
  first <- folds[fold == min(fold)]
  last <- folds[fold == max(fold)]
  tested <- as.integer(last$test_end - first$test_start) + 1L
  data.table::data.table(
    Period = c("First training window", "Skipped", "Test windows", "Holdout"),
    From = c(long_date(first$train_start), long_date(first$train_end + 1L), long_date(first$test_start), long_date(holdout_start)),
    To = c(long_date(first$train_end), long_date(first$test_start - 1L), long_date(last$test_end), if (is.null(record)) "not loaded" else long_date(as.Date(record$last_day))),
    Days = c(
      plain(as.integer(first$train_end - first$train_start) + 1L, 0),
      plain(as.integer(first$test_start - first$train_end) - 1L, 0),
      sprintf("%s in %d windows", plain(tested, 0), nrow(folds)),
      if (is.null(record)) "not opened" else sprintf("%s, opened once", plain(as.integer(as.Date(record$last_day) - as.Date(record$first_day)) + 1L, 0))
    )
  )
}

headline_sheet <- function(s) {
  table <- headline_table(s)
  # a book that never traded has no profit per mwh and no hit rate
  table[, `Net per MWh` := or_none(s$net_per_mwh, `Net per MWh`)]
  table[, `Hit rate` := or_none(s$hit_rate, `Hit rate`)]
  table[, `Sharpe interval` := or_none(s$sharpe_low, paste(plain(s$sharpe_low), "to", plain(s$sharpe_high)))]
  # baselines were not picked from the tries so they stay empty here
  table[, `Deflated Sharpe` := or_none(s$deflated_sharpe, chance(s$deflated_sharpe))]
  table[, `Break-even cost` := or_none(s$break_even_cost, cents(s$break_even_cost))]
  data.table::setcolorder(table, c("Strategy", "MWh traded", "Net P&L", "Net per MWh", "Sharpe", "Sharpe interval", "Deflated Sharpe"))
  table[]
}

# every logged setup for these test days with training and test results next to each other
trial_sheet <- function(trial_days, log) {
  rows <- study_trials(log, min(trial_days$delivery_date), max(trial_days$delivery_date))
  # each setup gets the same correction as the headline and none of them is a baseline
  deflated <- deflate_strategies(trial_days, log, baselines = character(0))
  # a setup from older settings is in the log but has no daily profit in this run
  value <- deflated$deflated_sharpe[match(rows$config_hash, deflated$strategy)]
  data.table::data.table(
    Signal = table_names(rows$signal),
    Setup = mapply(setup_label, rows$threshold, rows$cutoff, USE.NAMES = FALSE),
    `Training Sharpe` = or_none(rows$train_sharpe, plain(rows$train_sharpe)),
    `Test Sharpe` = or_none(rows$test_sharpe, plain(rows$test_sharpe)),
    `Deflated Sharpe` = or_none(value, chance(value)),
    `Test net P&L` = money(rows$test_net_pnl),
    `Test MWh` = plain(rows$test_mwh, 0),
    `Test net per MWh` = or_none(rows$test_net_per_mwh, cents(rows$test_net_per_mwh)),
    # enough of the hash to find the line in the log
    `Config hash` = substr(rows$config_hash, 1, 8)
  )
}

# the verdict is worked out so the text cannot disagree with the table
verdict <- function(s) {
  picked <- s[!is.na(trials)]
  passed <- picked[!is.na(deflated_sharpe) & deflated_sharpe >= 0.95, strategy]
  best <- picked[which.max(sharpe)]
  paste0(
    "The best signal is ", table_names(best$strategy), " with a Sharpe ratio of ", plain(best$sharpe), ". With ", best$trials,
    " setups tried, luck alone would be expected to give a best Sharpe of about ", plain(best$lucky_sharpe), ". ",
    if (length(passed) == 0) "No signal reaches the usual bar of 0.95 on the deflated Sharpe ratio, so none is significant."
    else paste0("These reach the usual bar of 0.95 on the deflated Sharpe ratio: ", paste(table_names(passed), collapse = ", "), ".")
  )
}

# the start date and what has been scored so far
ledger_panel <- function(ledger) {
  log <- ledger$log
  scores <- ledger$scores
  if (nrow(log) == 0) {
    return(list(start = "The ledger has no rows yet, so it has no start date. The first scheduled run sets it.", status = NULL, results = NULL))
  }
  days <- as.Date(unique(log$delivery_date))
  span <- as.integer(max(days) - min(days)) + 1L
  first_written <- format(parse_utc(log$written_at[1]), "%Y-%m-%d %H:%M", tz = market_tz)
  start <- paste0(
    "The ledger starts with delivery on ", long_date(min(days)), ". That first entry was written on ",
    long_date(as.Date(substr(first_written, 1, 10))), " at ", substr(first_written, 12, 16), " New York time, before bids closed."
  )
  status <- data.table::data.table(
    `First delivery day` = long_date(min(days)), `Last delivery day` = long_date(max(days)),
    `Days written` = plain(length(days), 0), `Days missing` = plain(span - length(days), 0),
    `Rows scored` = plain(nrow(scores), 0), `Rows pending` = plain(nrow(log) - nrow(scores), 0)
  )
  # rows without a score keep a missing value here and never a zero
  rows <- merge(log[, .(row, strategy)], scores[, .(row, mwh, net_pnl)], by = "row", all.x = TRUE)
  book <- rows[, .(
    scored = sum(!is.na(net_pnl)), pending = sum(is.na(net_pnl)),
    mwh = sum(mwh, na.rm = TRUE), net = sum(net_pnl, na.rm = TRUE)
  ), by = strategy]
  # same order as the other tables
  book <- book[order(match(strategy, names(strategy_labels())))]
  results <- data.table::data.table(
    Strategy = table_names(book$strategy), `Rows scored` = plain(book$scored, 0), `Rows pending` = plain(book$pending, 0),
    `MWh traded` = or_none(ifelse(book$scored > 0, 1, NA), plain(book$mwh, 0)),
    `Net P&L` = or_none(ifelse(book$scored > 0, 1, NA), money(book$net)),
    `Net per MWh` = or_none(ifelse(book$mwh > 0, 1, NA), cents(book$net / book$mwh))
  )
  list(start = start, status = status, results = results)
}

# nothing at all while the holdout is closed
holdout_panel <- function(holdout, primary) {
  if (is.null(holdout)) return(NULL)
  row <- holdout$summary[strategy == primary]
  record <- holdout$record
  list(
    text = paste0(
      "The settings were frozen in the commit tagged ", record$tag, " and the holdout was opened once, on ", long_date(as.Date(substr(record$unlocked_at, 1, 10))),
      ". The verdict is about one signal named before that: ", table_names(primary), ". Verdict: ", holdout_verdict(holdout$summary, primary),
      ", with a net P&L of ", money(row$net_pnl), " and a Sharpe ratio of ", plain(row$sharpe), "."
    ),
    table = holdout_table(holdout$summary)
  )
}

# all numbers and figures are made here where targets can see the functions they use
tearsheet_parts <- function(daily, folds, exposure, sweep, zeros, summary, trial_days, log, cost_per_mwh, holdout_start, is_sample, ledger, holdout = NULL, primary = NULL) {
  # a figure of other days than the windows would be marked wrong
  if (min(daily$delivery_date) != min(folds$test_start) || max(daily$delivery_date) != max(folds$test_end)) {
    stop("the daily profits do not cover the test windows")
  }
  # keeps the last date label from being cut off
  room <- ggplot2::theme(panel.spacing.x = ggplot2::unit(2, "lines"), plot.margin = ggplot2::margin(6, 24, 6, 6))
  list(
    is_sample = is_sample,
    span = paste(long_date(min(folds$test_start)), "to", long_date(max(folds$test_end))),
    cost = money(cost_per_mwh, 4),
    verdict = verdict(summary),
    headline = headline_sheet(summary),
    periods = period_table(folds, as.Date(holdout_start), holdout$record),
    trials = trial_sheet(trial_days, log),
    windows = draw_windows(folds),
    equity = draw_equity(daily, folds) + room,
    drawdown = draw_drawdown(daily, folds) + room,
    heatmap = draw_exposure(exposure),
    costs = draw_costs(sweep, zeros, cost_per_mwh),
    holdout = holdout_panel(holdout, primary),
    ledger = ledger_panel(ledger)
  )
}

render_tearsheet <- function(template, parts, path) {
  if (!rmarkdown::pandoc_available("2.0")) stop("the tear sheet needs pandoc, see How to run in README.md")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  # knitr leaves its figures here and the page has its own copy inside
  work <- tempfile("tearsheet")
  dir.create(work)
  on.exit(unlink(work, recursive = TRUE))
  # the template only sees the finished parts
  page <- new.env(parent = globalenv())
  page$parts <- parts
  rmarkdown::render(
    template,
    output_file = basename(path), output_dir = normalizePath(dirname(path)),
    intermediates_dir = work, envir = page, quiet = TRUE
  )
  path
}
