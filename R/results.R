compare_strategies <- function(positions, position_mw, cost_per_mwh, seed) {
  runs <- split(positions, by = "strategy")
  # any signal gives the baselines their rows since they must all match
  rows <- runs[[1]]
  market <- c("delivery_date", "hour_local", "occurrence", "zone", "dam", "rt")
  for (run in runs) {
    same <- isTRUE(all.equal(run[, market, with = FALSE], rows[, market, with = FALSE]))
    if (!same) stop("signals were not tested on the same rows: ", run$strategy[1])
  }
  books <- c(
    lapply(runs, `[[`, "position_mw"),
    list(
      always_sell = always_sell_position(rows, position_mw),
      random = random_position(rows, position_mw, seed)
    )
  )
  data.table::rbindlist(
    lapply(books, function(p) daily_pnl(rows, p, cost_per_mwh)),
    idcol = "strategy"
  )
}

summarise_strategies <- function(daily) {
  daily[, risk_summary(.SD), by = strategy]
}

add_intervals <- function(summary, intervals) {
  if (!identical(summary$strategy, intervals$strategy)) stop("intervals are for other strategies than the summary")
  cbind(summary, intervals[, !"strategy"])
}

strategy_labels <- function() {
  signals <- vapply(signal_registry(), `[[`, character(1), "label")
  filtered <- stats::setNames(paste0(signals, ", filtered"), filtered_name(names(signals)))
  c(signals, filtered, always_sell = "Always sell day-ahead", random = "Random direction")
}

plot_equity <- function(daily, path) {
  curve <- data.table::copy(daily)[, equity := cumsum(pnl), by = strategy]
  labels <- strategy_labels()
  labels <- labels[!names(labels) %in% filtered_name(names(labels))]
  panels <- c("No filter", "With volatility filter")
  curve[, panel := panels[1 + endsWith(strategy, filtered_name(""))]]
  # the filtered line takes the colour of its signal
  curve[, strategy := sub(paste0(filtered_name(""), "$"), "", strategy)]
  # baselines go in both panels to compare against
  baselines <- curve[strategy %in% c("always_sell", "random")][, panel := panels[2]]
  curve <- rbind(curve, baselines)
  # baselines keep their colours when a signal is added
  signal_colours <- c("#0072B2", "#009E73", "#CC79A7", "#E69F00", "#56B4E9")
  colours <- c(signal_colours[seq_len(length(labels) - 2)], "#D55E00", "grey45")
  curve[, strategy := factor(labels[strategy], levels = labels)]
  figure <- ggplot2::ggplot(curve, ggplot2::aes(delivery_date, equity, colour = strategy)) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_line(linewidth = 0.6) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_colour_manual(values = stats::setNames(colours, labels)) +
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
