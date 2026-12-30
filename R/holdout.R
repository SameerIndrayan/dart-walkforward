# the same 30 day windows kept going and only the ones that reach the wanted days
holdout_folds <- function(cfg, first_day, last_day) {
  w <- cfg$walkforward
  folds <- make_folds(cfg$data$first_month, last_day, w$train_days, w$test_days, w$embargo_days)
  folds[test_end >= as.Date(first_day)]
}

# days nyiso posted day ahead prices for but not every real time price
realtime_gaps <- function(prices) sort(unique(prices[is.na(rt), delivery_date]))

# two 2025 files were posted without their sixth day and bids never look that far ahead
holdout_forecast_days <- 5L

# research months are already in data/raw and anything later needs the unlock
fetch_holdout <- function(cfg, first_day, last_day, unlock_path, raw_dir = "data/raw", holdout_dir = "data/holdout", download = download_month) {
  # checked before the first download
  if (as.Date(last_day) >= as.Date(cfg$data$holdout_start)) require_unlock(cfg, unlock_path)
  # two more days since a bid uses a forecast from the day before
  start <- min(holdout_folds(cfg, first_day, last_day)$train_start) - longest_look(cfg) - 3L
  months <- month_sequence(format(start, "%Y-%m-01"), format(as.Date(last_day), "%Y-%m-01"))
  get <- function(feed) {
    vapply(as.character(months), function(month) {
      download(feed, month, if (as.Date(month) < as.Date(cfg$data$holdout_start)) raw_dir else holdout_dir)
    }, character(1), USE.NAMES = FALSE)
  }
  files <- list(dam = get("dam"), rt = get("rt"), forecast = get("forecast"))
  zones <- cfg$data$zones
  prices <- data.table::rbindlist(Map(read_price_month, files$dam, files$rt, MoreArgs = list(zones = zones)))
  forecasts <- data.table::rbindlist(lapply(files$forecast, read_forecast_zip, zones = zones))
  # cut from every file so all of them get the same check
  forecasts <- forecasts[delivery_date < first_day + holdout_forecast_days]
  # a day in neither price file would be scored as a day with no trades
  days <- month_days(min(months), max(months))
  list(
    # a gap blanks the day for every zone and a missing day ahead price still stops the run
    prices = check_live_prices(prices, zones, realtime_gaps(prices), days),
    # the last files reach a few days past the end
    forecasts = drop_holdout(require_forecast_quality(forecasts, zones, holdout_forecast_days, days), as.Date(last_day) + 1L),
    files = unlist(files, use.names = FALSE)
  )
}

# the steps of the pipeline in one go with nothing left to choose
run_frozen <- function(prices, forecasts, cfg, folds, sql_dir = "sql") {
  deadline_hour <- cfg$timing$bid_deadline_hour
  sql_file <- function(name) file.path(sql_dir, basename(name))
  bids <- prices[, .(delivery_date, hour_local, occurrence, zone)]
  loads <- join_bid_forecasts(bids, forecasts, deadline_hour, sql_file("bid_forecast.sql"))
  volatility <- build_volatility(prices, cfg$volatility_filter[c("lookback_days", "min_days")], deadline_hour, sql_file("volatility.sql"))
  size <- cfg$execution$position_mw
  cost <- cfg$execution$cost_per_mwh
  runs <- lapply(unname(declared_signals(cfg$signals)), function(spec) {
    table <- build_signal(spec, signal_input(spec, prices, loads), deadline_hour, sql_file(spec$sql))
    # an hour with no outcome can neither be trained on nor scored
    table <- fit_signal(spec, table[!is.na(dam - rt)], folds)$table
    run <- backtest_signal(table, folds, cfg$walkforward$thresholds, size, cost)
    list(run, filter_signal(table, volatility, run, folds, cfg$volatility_filter$cutoff_quantiles, size, cost))
  })
  runs <- unlist(runs, recursive = FALSE)
  list(positions = stack_runs(runs, "positions"), trials = stack_runs(runs, "trials"))
}

# a day without real time prices counts as a day with no trades so the calendar has no holes
add_flat_days <- function(daily, first_day, last_day) {
  days <- seq(as.Date(first_day), as.Date(last_day), by = "day")
  every <- daily[, .(delivery_date = days), by = strategy]
  out <- daily[every, on = c("strategy", "delivery_date")]
  out[is.na(mwh), `:=`(pnl = 0, mwh = 0)][]
}

score_frozen <- function(positions, cfg, first_day, last_day) {
  cost <- cfg$execution$cost_per_mwh
  # the first window began in december and those days were already scored
  tested <- positions[delivery_date >= as.Date(first_day) & delivery_date <= as.Date(last_day)]
  daily <- compare_strategies(tested, cfg$execution$position_mw, cost, cfg$baseline$random_seed)
  daily <- add_flat_days(daily, first_day, last_day)
  summary <- Reduce(add_columns, list(
    summarise_strategies(daily), bootstrap_intervals(daily, cfg$bootstrap), break_even(daily, cost, cfg$execution$fee_per_mwh)
  ))
  list(daily = daily, summary = summary)
}

# the words were fixed before the run so the result cannot pick them
holdout_verdict <- function(summary, primary) {
  row <- summary[strategy == primary]
  if (nrow(row) != 1) stop("no result for ", primary)
  if (row$net_pnl <= 0) return("failed")
  # an interval can be empty when nothing traded
  if (!is.na(row$sharpe_low) && row$sharpe_low > 0) "held up" else "inconclusive"
}

# days the research run also covered have to come out the same to the cent
check_against_research <- function(positions, research, cost_per_mwh) {
  daily <- positions[, daily_pnl(.SD, position_mw, cost_per_mwh), by = strategy]
  both <- merge(daily, research, by = c("strategy", "delivery_date"), suffixes = c("", "_research"))
  if (nrow(both) == 0) stop("no day in common with the research run")
  off <- both[abs(pnl - pnl_research) > 0.005 | mwh != mwh_research]
  if (nrow(off) > 0) stop("different from the research run on ", nrow(off), " rows, first ", off$strategy[1], " on ", off$delivery_date[1])
  nrow(both)
}

# the first result stays and a rerun only has to agree with it
write_once <- function(table, path) {
  if (!file.exists(path)) return(write_table(table, path))
  fresh <- read_back(table)
  same <- isTRUE(all.equal(data.table::fread(path), fresh, tolerance = 1e-6, check.attributes = FALSE))
  if (!same) stop("a rerun gave something else than ", path, " and the first result stays")
  path
}

# through a file so both sides went through the same rounding and types
read_back <- function(table) {
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path))
  data.table::fread(write_table(table, path))
}
