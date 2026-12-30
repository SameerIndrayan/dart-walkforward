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

draw_costs <- function(sweep, zeros, cost_per_mwh) {
  # baselines trade every hour and would squash the signals
  baselines <- c("always_sell", "random")
  curve <- label_panels(sweep[!strategy %in% baselines])
  points <- zeros[!strategy %in% baselines & break_even_cost >= 0 & break_even_cost <= max(sweep$cost_per_mwh)]
  points <- label_panels(points)[order(panel, break_even_cost)]
  # labels sit up and right unless the next dot is close and then they go down and left
  points[, crowded := data.table::shift(break_even_cost, type = "lead", fill = Inf) - break_even_cost < max(sweep$cost_per_mwh) / 8, by = panel]
  ggplot2::ggplot(curve, ggplot2::aes(cost_per_mwh, sharpe, colour = strategy)) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_vline(xintercept = cost_per_mwh, linewidth = 0.4, linetype = "dashed", colour = "grey45") +
    # a signal that never trades has no curve worth warning about
    ggplot2::geom_line(linewidth = 0.7, na.rm = TRUE) +
    ggplot2::geom_point(data = points, ggplot2::aes(break_even_cost, 0), size = 2.6, show.legend = FALSE) +
    # white behind the number so a line crossing it does not hide it
    ggplot2::geom_label(
      data = points,
      ggplot2::aes(break_even_cost, 0, label = sprintf("$%.2f", break_even_cost), hjust = ifelse(crowded, 1.2, -0.2), vjust = ifelse(crowded, 1.5, -0.5)),
      colour = "grey20", fill = "white", linewidth = 0, label.padding = ggplot2::unit(0.1, "lines"), size = 3.4, show.legend = FALSE
    ) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_colour_manual(values = strategy_colours()) +
    ggplot2::labs(
      x = "Cost per MWh (USD)", y = "Annualised Sharpe ratio", colour = NULL,
      title = "Out-of-sample Sharpe ratio of the same trades at other costs",
      subtitle = sprintf("Dots are break-even costs. The dashed line is the $%.4f used in the backtest.", cost_per_mwh)
    ) +
    figure_theme()
}

plot_costs <- function(sweep, zeros, cost_per_mwh, path) save_figure(draw_costs(sweep, zeros, cost_per_mwh), path)
