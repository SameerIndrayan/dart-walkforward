library(targets)
library(data.table)

tar_source("R")

# point DART_CONFIG at config-extract.yml to run offline on the committed sample
config_path <- Sys.getenv("DART_CONFIG", "config.yml")
cfg <- read_config(config_path)
out_dir <- file.path("output", cfg$data$source)
# the research log is committed and the sample keeps its own out of the way
log_path <- if (cfg$data$source == "raw") "data/trial_log.csv" else file.path(out_dir, "trial_log.csv")
# read here since the file may not exist yet and targets still sees when its content changes
forward_ledger <- read_scored_ledger("data/forward_ledger.csv", cfg$timing$bid_deadline_hour)
# the sample has nothing to do with the holdout so its page leaves it out
holdout <- if (cfg$data$source == "raw") read_holdout("data/holdout_unlock.csv", "results") else NULL
holdout_primary <- cfg$holdout$primary

price_targets <- if (cfg$data$source == "raw") {
  list(
    tar_target(month, as.character(month_sequence(data_cfg$first_month, data_cfg$last_month))),
    # one file target per month so a changed month only reruns itself
    tar_target(dam_zip, download_month("dam", month, "data/raw"), pattern = map(month), format = "file"),
    tar_target(rt_zip, download_month("rt", month, "data/raw"), pattern = map(month), format = "file"),
    tar_target(
      prices,
      read_price_month(dam_zip, rt_zip, zones),
      pattern = map(dam_zip, rt_zip)
    ),
    tar_target(forecast_zip, download_month("forecast", month, "data/raw"), pattern = map(month), format = "file"),
    tar_target(forecasts, read_forecast_zip(forecast_zip, zones), pattern = map(forecast_zip))
  )
} else {
  list(
    tar_target(extract_file, data_cfg$extract, format = "file"),
    tar_target(prices, read_extract(extract_file)),
    tar_target(forecast_extract_file, data_cfg$forecast_extract, format = "file"),
    tar_target(forecasts, read_forecast_extract(forecast_extract_file))
  )
}

# only these read cfg so an edit stops at the sections it did not touch
config_targets <- list(
  tar_target(data_cfg, cfg$data),
  # split from data_cfg so adding a month does not reparse the old ones
  tar_target(zones, data_cfg$zones),
  # the days the config asks for and not the ones the files happen to have
  tar_target(study_days, month_days(data_cfg$first_month, data_cfg$last_month)),
  tar_target(timing_cfg, cfg$timing),
  tar_target(signals_cfg, cfg$signals),
  tar_target(walkforward_cfg, cfg$walkforward),
  tar_target(filter_cfg, cfg$volatility_filter),
  # split off so new cutoff choices do not measure volatility again
  tar_target(volatility_window, filter_cfg[c("lookback_days", "min_days")]),
  tar_target(execution_cfg, cfg$execution),
  tar_target(sweep_cfg, cfg$cost_sweep),
  tar_target(baseline_cfg, cfg$baseline),
  tar_target(bootstrap_cfg, cfg$bootstrap),
  tar_target(overfit_cfg, cfg$overfit)
)

list(
  config_targets,
  price_targets,
  tar_target(checked_prices, require_quality(prices, zones, study_days)),
  tar_target(
    checked_forecasts,
    drop_holdout(require_forecast_quality(forecasts, zones, file_days = study_days), data_cfg$holdout_start)
  ),
  # only the keys so a corrected price does not redo the forecast join
  tar_target(bids, checked_prices[, .(delivery_date, hour_local, occurrence, zone)]),
  tar_target(forecast_sql_file, "sql/bid_forecast.sql", format = "file"),
  tar_target(
    bid_forecasts,
    join_bid_forecasts(bids, checked_forecasts, timing_cfg$bid_deadline_hour, forecast_sql_file)
  ),
  # one branch per signal so editing one leaves the others alone
  tar_target(signal_spec, declared_signals(signals_cfg), iteration = "list"),
  tar_target(signal_sql, signal_spec$sql, pattern = map(signal_spec), format = "file"),
  # its own step so a new forecast stops here for signals that only use prices
  tar_target(
    signal_rows,
    signal_input(signal_spec, checked_prices, bid_forecasts),
    pattern = map(signal_spec),
    iteration = "list"
  ),
  tar_target(
    signal_table,
    build_signal(signal_spec, signal_rows, timing_cfg$bid_deadline_hour, signal_sql),
    pattern = map(signal_spec, signal_rows, signal_sql)
  ),
  tar_target(
    folds,
    make_folds(
      # days come from the prices so every signal gets the same windows
      min(bids$delivery_date), max(bids$delivery_date),
      walkforward_cfg$train_days, walkforward_cfg$test_days, walkforward_cfg$embargo_days
    )
  ),
  # the model is refit in every fold and the other signals pass straight through
  tar_target(
    fitted_signal,
    fit_signal(signal_spec, signal_table, folds),
    pattern = map(signal_spec, signal_table),
    iteration = "list"
  ),
  tar_target(
    backtest,
    backtest_signal(
      fitted_signal$table, folds, walkforward_cfg$thresholds,
      execution_cfg$position_mw, execution_cfg$cost_per_mwh
    ),
    pattern = map(fitted_signal),
    iteration = "list"
  ),
  tar_target(volatility_sql_file, "sql/volatility.sql", format = "file"),
  # only prices go in so every signal shares one table
  tar_target(
    volatility,
    build_volatility(checked_prices, volatility_window, timing_cfg$bid_deadline_hour, volatility_sql_file)
  ),
  tar_target(
    filtered_backtest,
    filter_signal(
      fitted_signal$table, volatility, backtest, folds, filter_cfg$cutoff_quantiles,
      execution_cfg$position_mw, execution_cfg$cost_per_mwh
    ),
    # each signal with its own finished backtest
    pattern = map(fitted_signal, backtest),
    iteration = "list"
  ),
  tar_target(
    daily,
    compare_strategies(
      stack_runs(c(backtest, filtered_backtest), "positions"), execution_cfg$position_mw,
      execution_cfg$cost_per_mwh, baseline_cfg$random_seed
    )
  ),
  # four decimals is exact since prices have two and the cost has four
  tar_target(daily_file, write_table(copy(daily)[, pnl := round(pnl, 4)], file.path(out_dir, "daily.csv")), format = "file"),
  # same books added up by zone and hour and not by day
  tar_target(
    exposure_table,
    strategy_exposure(
      stack_runs(c(backtest, filtered_backtest), "positions"), execution_cfg$position_mw,
      execution_cfg$cost_per_mwh, baseline_cfg$random_seed
    )
  ),
  tar_target(exposure_file, write_table(exposure_table, file.path(out_dir, "exposure.csv")), format = "file"),
  tar_target(exposure_figure, plot_exposure(exposure_table, file.path(out_dir, "exposure.png")), format = "file"),
  tar_target(turnover_table, turnover(exposure_table, data.table::uniqueN(daily$delivery_date), execution_cfg$position_mw)),
  # how much is left without the best and worst days
  tar_target(
    concentration_file,
    write_table(profit_concentration(daily), file.path(out_dir, "concentration.csv")),
    format = "file"
  ),
  # resampled blocks of days shared by every strategy
  tar_target(interval_table, bootstrap_intervals(daily, bootstrap_cfg)),
  # reads the log after this run is in it so every try counts
  tar_target(deflated_table, deflate_strategies(daily, read_trial_log(trial_log))),
  # the cost where each net profit would be zero
  tar_target(break_even_table, break_even(daily, execution_cfg$cost_per_mwh, execution_cfg$fee_per_mwh)),
  tar_target(
    summary_table,
    # each table adds its columns next to the plain numbers
    Reduce(add_columns, list(summarise_strategies(daily), interval_table, deflated_table, break_even_table, turnover_table))
  ),
  tar_target(summary_file, write_table(summary_table, file.path(out_dir, "summary.csv")), format = "file"),
  # positions stay as they were and only the cost changes
  tar_target(sweep_table, sweep_costs(daily, execution_cfg$cost_per_mwh, sweep_cfg)),
  tar_target(sweep_file, write_table(sweep_table, file.path(out_dir, "cost_sweep.csv")), format = "file"),
  tar_target(
    sweep_figure,
    plot_costs(sweep_table, break_even_table, execution_cfg$cost_per_mwh, file.path(out_dir, "cost_sweep.png")),
    format = "file"
  ),
  tar_target(
    trials_file,
    write_table(stack_runs(c(backtest, filtered_backtest), "trials"), file.path(out_dir, "trials.csv")),
    format = "file"
  ),
  # one row per setup with its results over all folds
  tar_target(
    trial_rows,
    score_trials(
      list_trials(signal_spec, folds, zones, timing_cfg, walkforward_cfg, filter_cfg, execution_cfg),
      backtest, filtered_backtest, execution_cfg$position_mw, execution_cfg$cost_per_mwh
    ),
    pattern = map(signal_spec, backtest, filtered_backtest)
  ),
  # adds to the file that is there and skips what it already has
  tar_target(trial_log, append_trials(trial_rows, log_path), format = "file"),
  # the log only has totals and the overfitting check needs every day
  tar_target(
    trial_days,
    trial_daily(trial_rows, backtest, filtered_backtest, execution_cfg$position_mw, execution_cfg$cost_per_mwh),
    pattern = map(trial_rows, backtest, filtered_backtest)
  ),
  # pick a winner on half of the test days and see where it ends up on the rest
  tar_target(split_table, overfit_splits(trial_days, overfit_cfg$blocks)),
  tar_target(splits_file, write_table(split_table, file.path(out_dir, "overfit_splits.csv")), format = "file"),
  tar_target(
    overfit_file,
    write_table(
      overfit_summary(split_table, trial_days, read_trial_log(trial_log), overfit_cfg$blocks),
      file.path(out_dir, "overfit.csv")
    ),
    format = "file"
  ),
  # every lambda tried in every fold with its weights
  tar_target(
    fits_file,
    write_table(stack_runs(fitted_signal, "fits"), file.path(out_dir, "fits.csv")),
    format = "file"
  ),
  tar_target(equity_file, plot_equity(daily, file.path(out_dir, "equity.png")), format = "file"),
  tar_target(tearsheet_template, "report/tearsheet.Rmd", format = "file"),
  # one page with all of the above
  tar_target(
    tearsheet_file,
    render_tearsheet(
      tearsheet_template,
      tearsheet_parts(
        daily, folds, exposure_table, sweep_table, break_even_table, summary_table, trial_days, read_trial_log(trial_log),
        execution_cfg$cost_per_mwh, data_cfg$holdout_start, data_cfg$source == "extract", forward_ledger,
        holdout, holdout_primary
      ),
      file.path(out_dir, "tearsheet.html")
    ),
    format = "file"
  )
)
