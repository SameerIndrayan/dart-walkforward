# an empty result is written as a word and not as NA
or_none <- function(value, shown) ifelse(is.na(value), "none", shown)

period_table <- function(folds, holdout_start) {
  first <- folds[fold == min(fold)]
  last <- folds[fold == max(fold)]
  tested <- as.integer(last$test_end - first$test_start) + 1L
  data.table::data.table(
    Period = c("First training window", "Skipped", "Test windows", "Holdout"),
    From = c(long_date(first$train_start), long_date(first$train_end + 1L), long_date(first$test_start), long_date(holdout_start)),
    To = c(long_date(first$train_end), long_date(first$test_start - 1L), long_date(last$test_end), "not loaded"),
    Days = c(
      plain(as.integer(first$train_end - first$train_start) + 1L, 0),
      plain(as.integer(first$test_start - first$train_end) - 1L, 0),
      sprintf("%s in %d windows", plain(tested, 0), nrow(folds)),
      "not opened"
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

# all numbers and figures are made here where targets can see the functions they use
tearsheet_parts <- function(daily, folds, exposure, sweep, zeros, summary, trial_days, log, cost_per_mwh, holdout_start, is_sample) {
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
    periods = period_table(folds, as.Date(holdout_start)),
    trials = trial_sheet(trial_days, log),
    windows = draw_windows(folds),
    equity = draw_equity(daily, folds) + room,
    drawdown = draw_drawdown(daily, folds) + room,
    heatmap = draw_exposure(exposure),
    costs = draw_costs(sweep, zeros, cost_per_mwh)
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
