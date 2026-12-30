# the unlock record and what the run left behind or nothing while the holdout is closed
read_holdout <- function(unlock_path, results_dir) {
  record <- read_unlock(unlock_path)
  summary_path <- file.path(results_dir, "holdout_summary.csv")
  # open but not run yet has nothing to show either
  if (is.null(record) || !file.exists(summary_path)) return(NULL)
  daily <- data.table::fread(file.path(results_dir, "holdout_daily.csv"))
  daily[, delivery_date := as.Date(delivery_date)]
  summary <- data.table::fread(summary_path)
  list(
    record = record,
    # same order as the other tables
    summary = summary[order(match(strategy, names(strategy_labels())))], daily = daily,
    trials = data.table::fread(file.path(results_dir, "holdout_trials.csv"))
  )
}

holdout_table <- function(s) {
  table <- headline_table(s)[, c("Strategy", "MWh traded", "Net P&L", "Net per MWh", "Sharpe", "Max drawdown", "Worst day", "Hit rate")]
  table[, `Sharpe interval` := or_none(s$sharpe_low, paste(plain(s$sharpe_low), "to", plain(s$sharpe_high)))]
  data.table::setcolorder(table, c("Strategy", "MWh traded", "Net P&L", "Net per MWh", "Sharpe", "Sharpe interval"))
  table[]
}

# research sharpe in front so both are read together
holdout_readme_tables <- function(h, research) {
  table <- holdout_table(h$summary)
  before <- plain(research$sharpe[match(h$summary$strategy, research$strategy)])
  list(holdout = unname(as.matrix(cbind(table[, 1:5], before, table[, 6:8]))))
}

holdout_facts <- function(h, research, primary) {
  s <- function(name, column) h$summary[strategy == name][[column]]
  days_of <- function(name) h$daily[strategy == name]
  net_in <- function(name, months) days_of(name)[data.table::month(delivery_date) %in% months, sum(pnl)]
  worst <- days_of("ridge")[order(pnl)][1:4]
  hard <- sort(worst$delivery_date)
  earlier <- year_rows(research$daily, primary)[year >= 2023, net]
  chosen <- h$trials[chosen == TRUE & strategy == primary]
  opened <- as.Date(substr(h$record$unlocked_at, 1, 10))
  gross <- s(primary, "break_even_cost") * s(primary, "mwh")
  c(
    sprintf(
      "It %s. The load forecast change signal lost %s in 2025 after costs, with a Sharpe ratio of %s (95%% interval %s to %s)",
      holdout_verdict(h$summary, primary), money(-s(primary, "net_pnl")), plain(s(primary, "sharpe")), plain(s(primary, "sharpe_low")), plain(s(primary, "sharpe_high"))
    ),
    sprintf("opened on %s at %s UTC", long_date(opened), substr(h$record$unlocked_at, 12, 16)),
    sprintf("settings hash `%s`", substr(h$record$config_hash, 1, 12)),
    sprintf("Before costs the load signal made %s, or %s per MWh, and the cost is $0.3833", money(gross), cents(s(primary, "break_even_cost"))),
    sprintf("lost %s in January and February, made %s in July and August", money(-net_in(primary, 1:2)), money(net_in(primary, 7:8))),
    sprintf("stayed out in %d of %d windows", sum(is.infinite(chosen$threshold)), nrow(chosen)),
    sprintf("2023, 2024 and 2025 lost %s, %s and %s", money(-earlier[1]), money(-earlier[2]), money(-s(primary, "net_pnl"))),
    sprintf(
      "Four days, %s to %s and %s, cost ridge %s. Its whole year is %s", format(hard[1], "%d"), long_date(hard[3]), long_date(hard[4]),
      money(-sum(worst$pnl)), money(s("ridge", "net_pnl"))
    ),
    sprintf("filtered ridge made %s with a Sharpe of %s", money(s("ridge_filtered", "net_pnl")), plain(s("ridge_filtered", "sharpe"))),
    sprintf("its interval starts at %s", plain(s("ridge_filtered", "sharpe_low")))
  )
}

# what the text says without a number
holdout_claims <- function(h, primary) {
  s <- h$summary
  signals <- s[!strategy %in% c("always_sell", "random")]
  c(
    "the holdout days add up to its summary" = all(abs(h$daily[s[, .(strategy)], on = "strategy", sum(pnl), by = .EACHI]$V1 - s$net_pnl) < 0.01),
    "every strategy has all 365 days" = all(s$days == 365) && all(h$daily[, .N, by = strategy]$N == 365),
    "no signal has a sharpe interval above zero in the holdout" = !any(signals$sharpe_low > 0, na.rm = TRUE),
    "no real time price was missing in 2025" = all(h$daily[strategy == "always_sell", mwh] > 0),
    "ridge sold every hour on its four worst days" =
      h$daily[strategy == "ridge"][order(pnl)][1:4, all(mwh == 264)] &&
        identical(h$daily[strategy == "ridge"][order(pnl)][1:4, pnl], h$daily[strategy == "always_sell"][order(pnl)][1:4, pnl])
  )
}

holdout_settings <- function() {
  c(
    "## 2025 holdout", "before any 2025 file", "The 30 day windows", "began on 13 December 2024", "its 2025 days",
    "earlier parts of 2025", "from 6 February and 8 May", "The 2025 result"
  )
}
