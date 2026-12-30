# profit and size of one book in every zone and hour of the day
zone_hour_pnl <- function(table, position_mw, cost_per_mwh) {
  hourly <- data.table::data.table(
    zone = table$zone,
    hour_local = table$hour_local,
    position_mw = position_mw,
    dam = table$dam,
    pnl = hourly_pnl(position_mw, table$dam, table$rt, cost_per_mwh)
  )
  # both 1 am hours of the november day land in hour 1
  hourly[, .(
    hours = .N,
    sold_mwh = sum(pmax(position_mw, 0)),
    bought_mwh = sum(pmax(-position_mw, 0)),
    mwh = sum(abs(position_mw)),
    # abs on the price too since day ahead can go below zero
    day_ahead_value = sum(abs(position_mw * dam)),
    net_pnl = sum(pnl)
  ), keyby = .(zone, hour_local)]
}

strategy_exposure <- function(positions, position_mw, cost_per_mwh, seed) {
  tested <- strategy_books(positions, position_mw, seed)
  data.table::rbindlist(
    lapply(tested$books, function(p) zone_hour_pnl(tested$rows, p, cost_per_mwh)),
    idcol = "strategy"
  )
}

# every position is closed at the real time price the same day so turnover is just what was traded
turnover <- function(exposure, days, position_mw) {
  exposure[, .(
    mwh_per_day = sum(mwh) / days,
    # 1 means the full size in every zone and hour
    share_of_limit = sum(mwh) / (sum(hours) * position_mw),
    day_ahead_value = sum(day_ahead_value)
  ), by = strategy]
}

# profit again after the best or worst days are taken out
drop_days <- function(pnl, mwh, count, side) {
  best_first <- order(-pnl)
  gone <- c(
    if (side %in% c("best", "both")) head(best_first, count),
    if (side %in% c("worst", "both")) tail(best_first, count)
  )
  # a short study can run out of days
  enough <- length(gone) < length(pnl)
  keep <- setdiff(seq_along(pnl), gone)
  data.table::data.table(
    dropped = side,
    days_each_side = count,
    days_left = if (enough) length(keep) else 0L,
    net_pnl = if (enough) sum(pnl[keep]) else NA_real_,
    net_per_mwh = if (enough) net_per_mwh(pnl[keep], mwh[keep]) else NA_real_,
    # dropped days are gone and not counted as zeros
    sharpe = if (enough) annualised_sharpe(pnl[keep]) else NA_real_
  )
}

profit_concentration <- function(daily, counts = c(1L, 5L, 10L)) {
  cases <- data.table::CJ(side = c("best", "worst", "both"), count = counts, sorted = FALSE)
  # the first row has every day to compare with
  cases <- rbind(data.table::data.table(side = "none", count = 0L), cases)
  daily[, data.table::rbindlist(Map(function(n, s) drop_days(pnl, mwh, n, s), cases$count, cases$side)), by = strategy]
}

# nyiso letters its zones a to k from the lake erie end to long island
zone_order <- c("WEST", "GENESE", "CENTRL", "NORTH", "MHK VL", "CAPITL", "HUD VL", "MILLWD", "DUNWOD", "N.Y.C.", "LONGIL")

draw_exposure <- function(exposure) {
  labels <- strategy_labels()[names(signal_registry())]
  # filtered rows and baselines are in the csv and would need six more panels
  cells <- exposure[strategy %in% names(labels)]
  cells[, panel := factor(labels[strategy], levels = labels)]
  # upstate at the top
  cells[, zone := factor(zone, levels = rev(union(zone_order, unique(zone))))]
  # same distance both ways so grey is always zero
  limit <- max(abs(cells$net_pnl), 1)
  ggplot2::ggplot(cells, ggplot2::aes(hour_local, zone, fill = net_pnl)) +
    ggplot2::geom_tile(colour = "white", linewidth = 0.4) +
    ggplot2::facet_wrap(~panel) +
    ggplot2::scale_fill_gradient2(
      low = "#B2182B", mid = "#F0EFEC", high = "#2166AC", limits = c(-limit, limit),
      labels = function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
    ) +
    ggplot2::scale_x_continuous(breaks = seq(0, 21, by = 3), expand = c(0, 0)) +
    ggplot2::labs(
      x = "Hour of the day (start, local time)", y = NULL, fill = "Net P&L (USD)",
      title = "Out-of-sample net P&L after costs by zone and hour"
    ) +
    figure_theme() +
    ggplot2::theme(panel.grid = ggplot2::element_blank(), legend.key.width = ggplot2::unit(2.2, "cm"))
}

plot_exposure <- function(exposure, path) save_figure(draw_exposure(exposure), path, height = 6.5)
