# one letter per hour with s for sell day ahead and b for buy and a dot for no trade
position_letters <- function(position_mw) {
  paste(c("B", ".", "S")[sign(position_mw) + 2], collapse = "")
}

# the same steps as the backtest with tomorrow as the last test day
live_positions <- function(prices, forecasts, cfg, day, sql_dir = "sql") {
  day <- as.Date(day)
  last_known <- day - 2L
  zones <- cfg$data$zones
  deadline_hour <- cfg$timing$bid_deadline_hour
  sql_file <- function(name) file.path(sql_dir, basename(name))
  # cut here too so later prices cannot get in even if they are handed over
  known <- prices[delivery_date <= last_known]
  if (nrow(known) == 0 || max(known$delivery_date) != last_known) stop("prices for ", last_known, " are not there yet")
  # today and tomorrow have hours to bid on and no prices
  ahead <- hour_grid(day - 1:0)[, .(zone = zones), by = .(delivery_date, hour_local, occurrence)]
  ahead[, `:=`(dam = NA_real_, rt = NA_real_)]
  rows <- rbind(known, ahead, use.names = TRUE)
  data.table::setkey(rows, delivery_date, hour_local, occurrence, zone)

  fold <- live_window(cfg, day)$fold
  bids <- rows[, .(delivery_date, hour_local, occurrence, zone)]
  loads <- join_bid_forecasts(bids, forecasts, deadline_hour, sql_file("bid_forecast.sql"))
  volatility <- build_volatility(rows, cfg$volatility_filter[c("lookback_days", "min_days")], deadline_hour, sql_file("volatility.sql"))
  size <- cfg$execution$position_mw
  cost <- cfg$execution$cost_per_mwh

  books <- lapply(unname(declared_signals(cfg$signals)), function(spec) {
    table <- build_signal(spec, signal_input(spec, rows, loads), deadline_hour, sql_file(spec$sql))
    # a past day with no outcome cannot be trained on
    table <- table[!is.na(dam - rt) | delivery_date > last_known]
    table <- fit_signal(spec, table, fold)$table
    run <- backtest_signal(table, fold, cfg$walkforward$thresholds, size, cost)
    filtered <- filter_signal(table, volatility, run, fold, cfg$volatility_filter$cutoff_quantiles, size, cost)
    setups <- list_trials(spec, fold, zones, cfg$timing, cfg$walkforward, cfg$volatility_filter, cfg$execution)
    # a changed setting shows up as a new code in the ledger
    setup_code <- function(share) sha256_text(paste(spec$name, setups[threshold == "picked" & cutoff == share, settings], sep = "\n"))
    rbind(
      data.table::copy(run$positions)[, `:=`(cutoff = "none", settings_hash = setup_code("none"))],
      data.table::copy(filtered$positions)[, `:=`(cutoff = number_text(cutoff), settings_hash = setup_code("picked"))],
      fill = TRUE
    )
  })
  tomorrow <- data.table::rbindlist(books, fill = TRUE)[delivery_date == day]
  # hour order so letter n is always the nth real hour of the day
  data.table::setorder(tomorrow, hour_local, occurrence)
  names_in_order <- as.vector(rbind(names(cfg$signals), filtered_name(names(cfg$signals))))
  tomorrow[, strategy := factor(strategy, levels = names_in_order)]
  tomorrow[, zone := factor(zone, levels = zones)]
  out <- tomorrow[, .(position_mw = number_text(size), positions = position_letters(position_mw)),
    keyby = .(delivery_date, strategy, zone, threshold = number_text(threshold), cutoff, settings_hash)
  ]
  data.table::setkey(out, NULL)
  out[, `:=`(strategy = as.character(strategy), zone = as.character(zone))]
  data.table::setcolorder(out, intersect(ledger_columns(), names(out)))
  out[]
}

# one try at writing tomorrow and safe to call every hour
run_ledger <- function(cfg, path, clock = Sys.time, fetch = fetch_live, sql_dir = "sql") {
  now <- clock()
  day <- tomorrow_in_market(now)
  deadline_hour <- cfg$timing$bid_deadline_hour
  # both checks come before any download
  if (as.character(day) %in% read_ledger(path, deadline_hour)$delivery_date) return(list(day = day, added = 0L))
  if (now >= bid_deadline(day, deadline_hour)) stop("bids for ", day, " are closed so nothing was written")
  live <- fetch(cfg, day, now)
  positions <- live_positions(live$prices, live$forecasts, cfg, day, sql_dir)
  # the stamp is the time of writing and not the time the download began
  list(day = day, added = append_ledger(positions, path, clock(), deadline_hour))
}
