# same trades at another cost and only the cost part of the profit moves
rescore_daily <- function(daily, old_cost, new_cost) {
  out <- data.table::copy(daily)
  out[, pnl := pnl + (old_cost - new_cost) * mwh][]
}

cost_grid <- function(sweep, cost_per_mwh) {
  # rounded so 0.15 is not printed as 0.15000000000000002
  grid <- round(seq(0, sweep$max_per_mwh, by = sweep$step_per_mwh), 10)
  # the cost really used gets its own row to check against the summary
  sort(unique(c(grid, round(cost_per_mwh, 10))))
}

sweep_costs <- function(daily, cost_per_mwh, sweep) {
  rows <- lapply(cost_grid(sweep, cost_per_mwh), function(cost) {
    rescore_daily(daily, cost_per_mwh, cost)[, .(
      cost_per_mwh = cost,
      net_pnl = sum(pnl),
      net_per_mwh = net_per_mwh(pnl, mwh),
      sharpe = annualised_sharpe(pnl)
    ), by = strategy]
  })
  data.table::rbindlist(rows)
}

# net profit is a straight line in the cost so the zero comes from one division
break_even <- function(daily, cost_per_mwh, fee_per_mwh) {
  # below zero means it already lost money with no costs at all
  out <- daily[, .(break_even_cost = cost_per_mwh + net_per_mwh(pnl, mwh)), by = strategy]
  # the fee is published so what is left is room for slippage
  out[, break_even_slippage := break_even_cost - fee_per_mwh][]
}
