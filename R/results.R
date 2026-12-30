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

# grey for the days nothing could be tested on yet and a line where testing starts
mark_periods <- function(folds) {
  first <- folds[fold == min(fold)]
  span <- c(first$train_start, first$test_start)
  list(
    ggplot2::annotate("rect", xmin = span[1], xmax = span[2], ymin = -Inf, ymax = Inf, fill = "grey88"),
    ggplot2::geom_vline(xintercept = span[2], linewidth = 0.4, linetype = "dashed", colour = "grey45"),
    ggplot2::annotate("text", x = mean(span), y = Inf, label = "train", vjust = 1.4, size = 3.4, colour = "grey30"),
    ggplot2::annotate("text", x = span[2], y = Inf, label = "test", hjust = -0.2, vjust = 1.4, size = 3.4, colour = "grey30")
  )
}

dollars_axis <- function(room_above = 0.05) {
  ggplot2::scale_y_continuous(expand = ggplot2::expansion(mult = c(0.05, room_above)), labels = function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE))
}

# the periods are left out when no folds are given
draw_equity <- function(daily, folds = NULL) {
  curve <- data.table::copy(daily)[, equity := cumsum(pnl), by = strategy]
  # baselines go in both panels to compare against
  baselines <- label_panels(curve[strategy %in% c("always_sell", "random")])[, panel := figure_panels()[2]]
  curve <- rbind(label_panels(curve), baselines)
  ggplot2::ggplot(curve, ggplot2::aes(delivery_date, equity, colour = strategy)) +
    (if (!is.null(folds)) mark_periods(folds)) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_line(linewidth = 0.6) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_colour_manual(values = strategy_colours()) +
    dollars_axis() +
    ggplot2::labs(
      x = NULL, y = "Cumulative net P&L (USD)", colour = NULL,
      title = "Out-of-sample net P&L after costs"
    ) +
    figure_theme()
}

plot_equity <- function(daily, path) save_figure(draw_equity(daily), path)

draw_drawdown <- function(daily, folds) {
  # always selling falls so far that the signals would look flat next to it
  signals <- daily[!strategy %in% c("always_sell", "random")]
  curve <- label_panels(signals[, .(delivery_date, fall = -drawdown(pnl)), by = strategy])
  ggplot2::ggplot(curve, ggplot2::aes(delivery_date, fall, colour = strategy)) +
    mark_periods(folds) +
    ggplot2::geom_hline(yintercept = 0, linewidth = 0.3, colour = "grey60") +
    ggplot2::geom_line(linewidth = 0.6) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_colour_manual(values = strategy_colours()) +
    # the lines start at the top so the period names need space over them
    dollars_axis(0.12) +
    ggplot2::labs(
      x = NULL, y = "Below the highest point so far (USD)", colour = NULL,
      title = "Out-of-sample drawdown after costs"
    ) +
    figure_theme()
}

# one row per window with its training days and the test days that follow
draw_windows <- function(folds) {
  bars <- rbind(
    folds[, .(fold, period = "train", from = train_start, to = train_end + 1L)],
    folds[, .(fold, period = "test", from = test_start, to = test_end + 1L)]
  )
  bars[, period := factor(period, levels = c("train", "test"))]
  ggplot2::ggplot(bars, ggplot2::aes(xmin = from, xmax = to, ymin = fold - 0.4, ymax = fold + 0.4, fill = period)) +
    ggplot2::geom_rect() +
    ggplot2::scale_fill_manual(values = c(train = "grey78", test = "grey20")) +
    # the first window sits at the top
    ggplot2::scale_y_reverse(breaks = function(limits) unique(round(pretty(range(folds$fold))))) +
    # rectangles lose the date type without this
    ggplot2::scale_x_date() +
    ggplot2::labs(x = NULL, y = "Window", fill = NULL, title = "Training and test days of every window") +
    figure_theme()
}

write_table <- function(table, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  data.table::fwrite(table, path)
  path
}
