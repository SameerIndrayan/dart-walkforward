# the rows every strategy was tested on and one column of positions per strategy
strategy_books <- function(positions, position_mw, seed) {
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
  list(rows = rows, books = books)
}

compare_strategies <- function(positions, position_mw, cost_per_mwh, seed) {
  tested <- strategy_books(positions, position_mw, seed)
  data.table::rbindlist(
    lapply(tested$books, function(p) daily_pnl(tested$rows, p, cost_per_mwh)),
    idcol = "strategy"
  )
}

summarise_strategies <- function(daily) {
  daily[, risk_summary(.SD), by = strategy]
}

add_columns <- function(summary, extra) {
  if (!identical(summary$strategy, extra$strategy)) stop("new columns are for other strategies than the summary")
  cbind(summary, extra[, !"strategy"])
}

strategy_labels <- function() {
  signals <- vapply(signal_registry(), `[[`, character(1), "label")
  filtered <- stats::setNames(paste0(signals, ", filtered"), filtered_name(names(signals)))
  c(signals, filtered, always_sell = "Always sell day-ahead", random = "Random direction")
}

unfiltered_labels <- function() {
  labels <- strategy_labels()
  labels[!names(labels) %in% filtered_name(names(labels))]
}

strategy_colours <- function() {
  labels <- unfiltered_labels()
  # baselines keep their colours when a signal is added
  signal_colours <- c("#0072B2", "#009E73", "#CC79A7", "#E69F00", "#56B4E9")
  stats::setNames(c(signal_colours[seq_len(length(labels) - 2)], "#D55E00", "grey45"), labels)
}

figure_panels <- function() c("No filter", "With volatility filter")

# filtered rows go to the second panel under the name of their signal
label_panels <- function(table) {
  table <- data.table::copy(table)
  table[, panel := figure_panels()[1 + endsWith(strategy, filtered_name(""))]]
  # the filtered line takes the colour of its signal
  table[, strategy := sub(paste0(filtered_name(""), "$"), "", strategy)]
  labels <- unfiltered_labels()
  table[, strategy := factor(labels[strategy], levels = labels)][]
}

figure_theme <- function() {
  ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(legend.position = "top", plot.background = ggplot2::element_rect(fill = "white", colour = NA))
}

save_figure <- function(figure, path, height = 5) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  ggplot2::ggsave(path, figure, width = 9, height = height, dpi = 130)
  path
}

plot_equity <- function(daily, path) {
  curve <- data.table::copy(daily)[, equity := cumsum(pnl), by = strategy]
  # baselines go in both panels to compare against
  baselines <- label_panels(curve[strategy %in% c("always_sell", "random")])[, panel := figure_panels()[2]]
  curve <- rbind(label_panels(curve), baselines)
  figure <- ggplot2::ggplot(curve, ggplot2::aes(delivery_date, equity, colour = strategy)) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_line(linewidth = 0.6) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_colour_manual(values = strategy_colours()) +
    ggplot2::scale_y_continuous(labels = function(x) format(x, big.mark = ",", scientific = FALSE)) +
    ggplot2::labs(
      x = NULL, y = "Cumulative net P&L (USD)", colour = NULL,
      title = "Out-of-sample net P&L after costs"
    ) +
    figure_theme()
  save_figure(figure, path)
}

write_table <- function(table, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  data.table::fwrite(table, path)
  path
}
