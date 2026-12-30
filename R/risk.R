# power trades every calendar day so a year is 365 observations
days_per_year <- 365

annualised_sharpe <- function(pnl) {
  if (length(pnl) < 2) return(NA_real_)
  spread <- stats::sd(pnl)
  # a book that never trades scores zero and not an error
  if (spread == 0) return(if (mean(pnl) == 0) 0 else NA_real_)
  mean(pnl) / spread * sqrt(days_per_year)
}

# how far each day ends below the highest point so far
drawdown <- function(pnl) {
  # start at zero so losing from day one counts
  equity <- c(0, cumsum(pnl))
  (cummax(equity) - equity)[-1]
}

max_drawdown <- function(pnl) max(drawdown(pnl))

expected_shortfall <- function(pnl, level = 0.95) {
  # the tiny nudge stops 0.05 times 20 rounding up to two days
  tail_days <- max(1L, ceiling(length(pnl) * (1 - level) - 1e-9))
  -mean(sort(pnl)[seq_len(tail_days)])
}

net_per_mwh <- function(pnl, mwh) {
  # nothing traded has no profit per mwh
  if (sum(mwh) > 0) sum(pnl) / sum(mwh) else NA_real_
}

risk_summary <- function(daily) {
  traded <- daily[mwh > 0]
  data.table::data.table(
    days = nrow(daily),
    days_traded = nrow(traded),
    mwh = sum(daily$mwh),
    net_pnl = sum(daily$pnl),
    net_per_mwh = net_per_mwh(daily$pnl, daily$mwh),
    sharpe = annualised_sharpe(daily$pnl),
    max_drawdown = max_drawdown(daily$pnl),
    es95 = expected_shortfall(daily$pnl),
    worst_day = min(daily$pnl),
    hit_rate = if (nrow(traded) > 0) mean(traded$pnl > 0) else NA_real_
  )
}
