library(targets)
library(data.table)

tar_source("R")

# point DART_CONFIG at config-extract.yml to run offline on the committed sample
config_path <- Sys.getenv("DART_CONFIG", "config.yml")
cfg <- read_config(config_path)
out_dir <- file.path("output", cfg$data$source)

price_targets <- if (cfg$data$source == "raw") {
  list(
    tar_target(month, as.character(month_sequence(cfg$data$first_month, cfg$data$last_month))),
    # one file target per month so a changed month only reruns itself
    tar_target(dam_zip, download_month("dam", month, "data/raw"), pattern = map(month), format = "file"),
    tar_target(rt_zip, download_month("rt", month, "data/raw"), pattern = map(month), format = "file"),
    tar_target(
      prices,
      read_price_month(dam_zip, rt_zip, cfg$data$zones),
      pattern = map(dam_zip, rt_zip)
    )
  )
} else {
  list(
    tar_target(extract_file, cfg$data$extract, format = "file"),
    tar_target(prices, read_extract(extract_file))
  )
}

list(
  price_targets,
  tar_target(checked_prices, require_quality(prices, cfg$data$zones)),
  tar_target(sql_file, "sql/lagged_dart.sql", format = "file"),
  tar_target(
    signal_table,
    build_signal_table(
      checked_prices, cfg$signal$lookback_days, cfg$signal$min_days,
      cfg$timing$bid_deadline_hour, sql_file
    )
  ),
  tar_target(
    folds,
    make_folds(
      min(signal_table$delivery_date), max(signal_table$delivery_date),
      cfg$walkforward$train_days, cfg$walkforward$test_days, cfg$walkforward$embargo_days
    )
  ),
  tar_target(
    backtest,
    run_walkforward(
      signal_table, folds, cfg$walkforward$thresholds,
      cfg$execution$position_mw, cfg$execution$cost_per_mwh
    )
  ),
  tar_target(
    daily,
    compare_strategies(
      backtest$positions, cfg$execution$position_mw,
      cfg$execution$cost_per_mwh, cfg$baseline$random_seed
    )
  ),
  tar_target(summary_table, summarise_strategies(daily)),
  tar_target(summary_file, write_table(summary_table, file.path(out_dir, "summary.csv")), format = "file"),
  tar_target(trials_file, write_table(backtest$trials, file.path(out_dir, "trials.csv")), format = "file"),
  tar_target(equity_file, plot_equity(daily, file.path(out_dir, "equity.png")), format = "file")
)
