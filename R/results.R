compare_strategies <- function(positions, position_mw, cost_per_mwh, seed) {
  # every strategy is scored on the same out of sample rows
  books <- list(
    lagged_dart = positions$position_mw,
    always_sell = always_sell_position(positions, position_mw),
    random = random_position(positions, position_mw, seed)
  )
  data.table::rbindlist(
    lapply(books, function(p) daily_pnl(positions, p, cost_per_mwh)),
    idcol = "strategy"
  )
}

summarise_strategies <- function(daily) {
  daily[, risk_summary(.SD), by = strategy]
}

plot_equity <- function(daily, path) {
  curve <- data.table::copy(daily)[, equity := cumsum(pnl), by = strategy]
  labels <- c(lagged_dart = "Lagged DART signal", always_sell = "Always sell day-ahead", random = "Random direction")
  curve[, strategy := factor(labels[strategy], levels = labels)]
  figure <- ggplot2::ggplot(curve, ggplot2::aes(delivery_date, equity, colour = strategy)) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_line(linewidth = 0.6) +
    ggplot2::scale_colour_manual(values = c("#0072B2", "#D55E00", "grey45")) +
    ggplot2::scale_y_continuous(labels = function(x) format(x, big.mark = ",", scientific = FALSE)) +
    ggplot2::labs(
      x = NULL, y = "Cumulative net P&L (USD)", colour = NULL,
      title = "Out-of-sample net P&L after costs"
    ) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(legend.position = "top", plot.background = ggplot2::element_rect(fill = "white", colour = NA))
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  ggplot2::ggsave(path, figure, width = 9, height = 5, dpi = 130)
  path
}

write_table <- function(table, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  data.table::fwrite(table, path)
  path
}
