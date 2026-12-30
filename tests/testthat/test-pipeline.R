# folder with its own copy of the pipeline and made up monthly zips
local_pipeline <- function(env = parent.frame()) {
  dir <- withr::local_tempdir(.local_envir = env)
  file.copy(repo_path("_targets.R"), dir)
  file.copy(repo_path(c("R", "sql", "report")), dir, recursive = TRUE)
  dir.create(file.path(dir, "data", "raw"), recursive = TRUE)
  # targets looks for the script and store in the working folder
  withr::local_dir(dir, .local_envir = env)
  withr::local_envvar(DART_CONFIG = "config.yml", .local_envir = env)
  for (month in c("2024-01-01", "2024-02-01", "2024-03-01", "2024-04-01")) {
    write_month(month)
    write_forecast_month(month)
  }
  cfg <- list(
    data = list(
      source = "raw", first_month = "2024-01-01", last_month = "2024-03-01",
      holdout_start = "2025-01-01", zones = "WEST"
    ),
    timing = list(bid_deadline_hour = 5L),
    signals = list(
      lagged_dart = list(lookback_days = 7L, min_days = 3L),
      same_hour_last_week = list(days_back = 7L),
      forecast_change = list(days_back = 7L),
      ridge = list(lookback_days = 7L, min_days = 3L, days_back = 7L, validate_days = 4L, seed = 3L, lambdas = c(0.5, 5))
    ),
    walkforward = list(train_days = 14L, test_days = 10L, embargo_days = 2L, thresholds = c(0, 1, Inf)),
    volatility_filter = list(lookback_days = 7L, min_days = 3L, cutoff_quantiles = c(0.5, 1)),
    execution = list(position_mw = 1, fee_per_mwh = 0.1, slippage_per_mwh = 0.2),
    cost_sweep = list(max_per_mwh = 2, step_per_mwh = 0.5),
    baseline = list(random_seed = 7L),
    bootstrap = list(block_days = 7L, resamples = 50L, level = 0.9, seed = 11L),
    overfit = list(blocks = 4L)
  )
  yaml::write_yaml(cfg, "config.yml")
}

write_month <- function(month, dam = 31) {
  first <- as.Date(month)
  days <- as.integer(seq(first, by = "month", length.out = 2)[2] - first)
  # real time cycles 28 29 30 so dart is 3 2 1 and never flat
  prices <- flat_prices(first, days, dam = dam)[, rt := 28 + as.integer(delivery_date) %% 3]
  write_feed("dam", month, prices, prices$dam)
  write_feed("rt", month, prices, prices$rt)
}

write_feed <- function(feed, month, prices, price) {
  stamp <- sprintf("%s %02d:00", format(prices$delivery_date, "%m/%d/%Y"), prices$hour_local)
  csv <- file.path(withr::local_tempdir(), paste0(feed, ".csv"))
  writeLines(c(paste(lbmp_header, collapse = ","), sprintf("%s,WEST,61752,%.2f,0.00,0.00", stamp, price)), csv)
  zip_path <- file.path("data", "raw", feed_file_name(feed, month))
  # zip adds to an old archive so start clean
  unlink(zip_path)
  utils::zip(zip_path, csv, flags = "-jq")
}

write_forecast_month <- function(month, load = 1000) {
  # the zip clock follows the session so pin it to new york
  withr::local_timezone(market_tz)
  first <- as.Date(month)
  days <- seq(first, seq(first, by = "month", length.out = 2)[2] - 1, by = "day")
  rows <- forecast_table(first, length(days), load = load)
  rows[, line := sprintf(
    "%s %02d:00,1,1,1,1,1,1,1,1,1,1,%d,1", format(delivery_date, "%m/%d/%Y"), hour_local, as.integer(load_mw)
  )]
  dir <- withr::local_tempdir()
  files <- file.path(dir, format(days, "%Y%m%disolf.csv"))
  for (i in seq_along(days)) {
    writeLines(c(paste(forecast_header, collapse = ","), rows[first_day == days[i], line]), files[i])
    Sys.setFileTime(files[i], rows[first_day == days[i], saved_at][1])
  }
  zip_path <- file.path("data", "raw", feed_file_name("forecast", month))
  unlink(zip_path)
  utils::zip(zip_path, files, flags = "-jqX")
}

edit_config <- function(section, key, value) {
  cfg <- yaml::read_yaml("config.yml")
  cfg[[section]][[key]] <- value
  yaml::write_yaml(cfg, "config.yml")
}

month_steps <- c("dam_zip", "rt_zip", "prices", "forecast_zip", "forecasts")
signal_steps <- c("signal_sql", "signal_rows", "signal_table", "fitted_signal", "backtest", "filtered_backtest", "trial_rows", "trial_days")
all_signals <- c("lagged_dart", "same_hour_last_week", "forecast_change", "ridge")

# names of everything that really ran with branches shown as name:month or name:signal
run_pipeline <- function() {
  targets::tar_make(reporter = "silent")
  progress <- targets::tar_progress()
  ran <- progress$name[progress$progress == "completed"]
  meta <- targets::tar_meta(fields = "children")
  months <- substr(targets::tar_read(month), 1, 7)
  for (stem in c(month_steps, signal_steps)) {
    labels <- if (stem %in% month_steps) months else all_signals
    branches <- meta$children[[match(stem, meta$name)]]
    hit <- match(ran, branches)
    ran[!is.na(hit)] <- paste0(stem, ":", labels[hit[!is.na(hit)]])
  }
  # the parent of a branch set is only bookkeeping
  sort(setdiff(ran, c(month_steps, signal_steps)))
}

# signals that read the load forecast
load_signals <- c("forecast_change", "ridge")

sweep_steps <- c("sweep_table", "sweep_file", "sweep_figure")
exposure_steps <- c("exposure_table", "exposure_file", "exposure_figure", "turnover_table")
report_steps <- c("daily", "daily_file", "concentration_file", exposure_steps, "interval_table", "deflated_table", "break_even_table", "summary_table", "summary_file", "equity_file", "tearsheet_file", sweep_steps)
# the overfitting check reads the daily profit of every setup
split_steps <- c("split_table", "splits_file", "overfit_file")

test_that("a rerun with nothing changed runs nothing", {
  local_pipeline()
  first <- run_pipeline()
  expect_true(all(paste0("prices:2024-0", 1:3) %in% first))
  expect_equal(run_pipeline(), character(0))
})

test_that("a changed month reruns that month and what comes after it", {
  local_pipeline()
  run_pipeline()
  before <- targets::tar_read(checked_prices)
  # february day ahead goes from 31 to 33 in both files of the month
  write_month("2024-02-01", dam = 33)
  expect_setequal(run_pipeline(), c(
    "dam_zip:2024-02", "rt_zip:2024-02", "prices:2024-02",
    "checked_prices", "bids", paste0("signal_rows:", all_signals), paste0("signal_table:", all_signals), paste0("fitted_signal:", all_signals), paste0("backtest:", all_signals),
    "volatility", paste0("filtered_backtest:", all_signals), paste0("trial_rows:", all_signals), paste0("trial_days:", all_signals),
    "fits_file", "trials_file", "trial_log", split_steps, report_steps
  ))
  # bids has the same keys as before so the folds and the forecast join are skipped
  after <- targets::tar_read(checked_prices)
  # 29 days of 24 hours moved and nothing else did
  expect_equal(sum(before$dam != after$dam), 29 * 24)
  expect_equal(unique(month(after$delivery_date[before$dam != after$dam])), 2)
})

test_that("a changed forecast month only rebuilds the signals that use it", {
  local_pipeline()
  run_pipeline()
  write_forecast_month("2024-02-01", load = 1100)
  expect_setequal(run_pipeline(), c(
    "forecast_zip:2024-02", "forecasts:2024-02", "checked_forecasts", "bid_forecasts",
    # every signal rechecks its rows but only two have new ones
    paste0("signal_rows:", all_signals), paste0("signal_table:", load_signals), paste0("fitted_signal:", load_signals),
    paste0("backtest:", load_signals), paste0("filtered_backtest:", load_signals), paste0("trial_rows:", load_signals), paste0("trial_days:", load_signals),
    "fits_file", "trials_file", "trial_log", split_steps, report_steps
  ))
  after <- targets::tar_read(checked_forecasts)
  # 2024 is a leap year so february has 29 files
  expect_equal(after[load_mw == 1100, uniqueN(first_day)], 29)
  expect_equal(unique(month(after[load_mw == 1100, first_day])), 2)
  joined <- targets::tar_read(bid_forecasts)
  # the feb 1 bid still uses the jan 31 file and the mar 1 bid uses the feb 29 file
  expect_equal(range(joined[load_mw == 1100, delivery_date]), as.Date(c("2024-02-02", "2024-03-01")))
  signal <- targets::tar_read(signal_table)[strategy == "forecast_change"]
  # 1000 to 1100 on feb 2 and back down to 1000 on mar 2
  expect_equal(unique(signal[delivery_date == as.Date("2024-02-02"), signal]), -10)
  expect_equal(unique(signal[delivery_date == as.Date("2024-03-02"), signal]), 100 * 100 / 1100)
})

test_that("a new cost keeps prices signals and folds", {
  local_pipeline()
  run_pipeline()
  before <- targets::tar_read(daily)[strategy == "always_sell"]
  edit_config("execution", "slippage_per_mwh", 0.7)
  ran <- run_pipeline()
  expect_true(all(c("execution_cfg", paste0("backtest:", all_signals), report_steps) %in% ran))
  expect_false(any(grepl("^(dam_zip|rt_zip|prices|forecast_zip|forecasts):", ran)))
  expect_false(any(grepl("^(month|checked_prices|signal_rows.*|signal_table.*|fitted_signal.*|fits_file|volatility|folds)$", ran)))
  after <- targets::tar_read(daily)[strategy == "always_sell"]
  # half a dollar more on every mwh traded
  expect_equal(before$pnl - after$pnl, 0.5 * before$mwh)
})

test_that("each other section only reaches its own steps", {
  local_pipeline()
  run_pipeline()
  # config targets always recheck so look at the real work only
  work <- function() grep("_cfg$|^zones$", run_pipeline(), value = TRUE, invert = TRUE)
  edit_config("baseline", "random_seed", 8L)
  expect_setequal(work(), report_steps)
  # new blocks only redo the intervals and the table they go in
  edit_config("bootstrap", "seed", 12L)
  expect_setequal(work(), c("interval_table", "summary_table", "summary_file", "tearsheet_file"))
  # more costs to try do not touch the trades or the summary
  edit_config("cost_sweep", "max_per_mwh", 3)
  expect_setequal(work(), c(sweep_steps, "tearsheet_file"))
  # new blocks for the overfitting check stay inside it
  edit_config("overfit", "blocks", 6L)
  expect_setequal(work(), split_steps)
  # more training pushes the first test day back a week
  edit_config("walkforward", "train_days", 21L)
  expect_setequal(work(), c(
    "folds", paste0("fitted_signal:", all_signals), "fits_file", paste0("backtest:", all_signals), paste0("filtered_backtest:", all_signals),
    paste0("trial_rows:", all_signals), paste0("trial_days:", all_signals), "trials_file", "trial_log", split_steps, report_steps
  ))
  # new cutoff choices keep the volatility and the unfiltered runs
  edit_config("volatility_filter", "cutoff_quantiles", c(0.8, 1))
  refiltered <- c("volatility_window", paste0("filtered_backtest:", all_signals), paste0("trial_rows:", all_signals), paste0("trial_days:", all_signals), "trials_file", "trial_log", split_steps, "daily", "exposure_table", "deflated_table", "summary_table", "summary_file", "tearsheet_file")
  # these made up prices are too calm for the filter so daily comes out the same and the intervals are skipped
  # the log still got longer so the deflated sharpe has more tries to pay for
  expect_setequal(work(), refiltered)
  # a new window measures volatility again but no signal moves
  edit_config("volatility_filter", "lookback_days", 6L)
  expect_setequal(work(), c("volatility", refiltered))
})

test_that("every signal reaches the results and editing one leaves the others alone", {
  local_pipeline()
  run_pipeline()
  expect_equal(targets::tar_read(summary_table)$strategy, c(all_signals, filtered_name(all_signals), "always_sell", "random"))
  # the file people read has the intervals next to the numbers they belong to
  written <- fread("output/raw/summary.csv")
  expect_true(all(c("sharpe_low", "net_per_mwh_high", "sharpe_minus_random_low", "net_per_mwh_minus_always_sell_high", "deflated_sharpe") %in% names(written)))
  sweep <- fread("output/raw/cost_sweep.csv")
  # 0 to 2 by 0.5 and the 0.3 that was really charged
  expect_equal(unique(sweep$cost_per_mwh), c(0, 0.3, 0.5, 1, 1.5, 2))
  # at the real cost the sweep has to give the summary back
  expect_equal(sweep[cost_per_mwh == 0.3, net_pnl], written$net_pnl)
  expect_equal(sweep[cost_per_mwh == 0.3, sharpe], written$sharpe)
  # with no cost left the profit per mwh is the break-even itself
  expect_equal(sweep[cost_per_mwh == 0, net_per_mwh], written$break_even_cost)
  expect_gt(file.size("output/raw/cost_sweep.png"), 0)
  page <- paste(readLines("output/raw/tearsheet.html", encoding = "UTF-8"), collapse = "\n")
  # the page has the same headline as the file
  expect_match(page, money(written[strategy == "always_sell", net_pnl]), fixed = TRUE)
  days <- fread("output/raw/daily.csv")
  # the daily file has to add up to the headline too
  expect_equal(days[, sum(pnl), by = strategy]$V1, written$net_pnl)
  expect_equal(days[, annualised_sharpe(pnl), by = strategy]$V1, written$sharpe)
  exposure <- fread("output/raw/exposure.csv")
  # zones and hours have to add up to the headline number of every strategy
  expect_equal(exposure[, sum(net_pnl), by = strategy]$V1, written$net_pnl)
  expect_equal(exposure[, sum(mwh), by = strategy]$V1, written$mwh)
  expect_gt(file.size("output/raw/exposure.png"), 0)
  # the baselines trade 24 hours a day in the one zone
  expect_equal(written[strategy == "always_sell", c(mwh_per_day, share_of_limit)], c(24, 1), tolerance = 0.01)
  concentration <- fread("output/raw/concentration.csv")
  # nothing dropped is the headline again and then three sides with 1 5 and 10 days
  expect_equal(concentration[dropped == "none", net_pnl], written$net_pnl)
  expect_equal(concentration[, .N, by = strategy]$N, rep(10, nrow(written)))
  trials <- fread("output/raw/trials.csv")
  # three thresholds in every fold for each signal
  expect_equal(trials[, .N, by = strategy]$strategy, c(all_signals, filtered_name(all_signals)))
  # and two cutoffs in every fold once filtered
  expect_equal(trials[, .N, by = strategy]$N, rep(c(3, 2) * nrow(targets::tar_read(folds)), each = length(all_signals)))
  before <- targets::tar_read(daily)
  # eight of the last seven days is impossible so this signal goes flat
  edit_config("signals", "lagged_dart", list(lookback_days = 7L, min_days = 8L))
  ran <- grep("_cfg$|^zones$", run_pipeline(), value = TRUE, invert = TRUE)
  expect_setequal(ran, c(
    "signal_spec", paste0(signal_steps, ":lagged_dart"), "fits_file", "trials_file", "trial_log", split_steps, report_steps
  ))
  after <- targets::tar_read(daily)
  edited <- c("lagged_dart", filtered_name("lagged_dart"))
  expect_equal(sum(after[strategy %in% edited, mwh]), 0)
  expect_equal(after[!strategy %in% edited], before[!strategy %in% edited])
})

test_that("a new ledger row or score only makes the page again", {
  local_pipeline()
  run_pipeline()
  path <- "data/forward_ledger.csv"
  append_ledger(toy_positions("2026-12-31", strrep(c("S", "."), 24), "ridge"), path, ny_time("2026-12-30 01:15:00"))
  expect_equal(run_pipeline(), "tearsheet_file")
  page <- function() paste(readLines("output/raw/tearsheet.html", encoding = "UTF-8"), collapse = " ")
  expect_match(page(), "31 December 2026", fixed = TRUE)
  prices <- flat_prices("2026-12-31", 1, zones = c("NORTH", "WEST"), dam = 1031, rt = 30)
  append_scores(prices, path, 0.5, ny_time("2027-01-01 01:15:00"))
  expect_equal(run_pipeline(), "tearsheet_file")
  # 24 times 1001 less 0.50 each
  expect_match(page(), "$24,012", fixed = TRUE)
  expect_equal(run_pipeline(), character(0))
})

test_that("adding a month only reads the new one", {
  local_pipeline()
  run_pipeline()
  edit_config("data", "last_month", "2024-04-01")
  ran <- run_pipeline()
  expect_equal(grep(":2024", ran, value = TRUE), c(
    "dam_zip:2024-04", "forecast_zip:2024-04", "forecasts:2024-04", "prices:2024-04", "rt_zip:2024-04"
  ))
})

test_that("the trial log grows by new setups only and never loses a line", {
  local_pipeline()
  run_pipeline()
  path <- "data/trial_log.csv"
  first <- readLines(path)
  log <- read_trial_log(path)
  # three thresholds and the picked one then one real cutoff and the picked one
  expect_equal(log[, .N, by = signal]$N, rep(3 + 1 + 1 + 1, length(all_signals)))
  # the rows with everything picked are the ones the summary reports
  summary <- fread("output/raw/summary.csv")
  expect_equal(log[threshold == "picked" & cutoff == "none", test_net_pnl], summary[strategy %in% all_signals, net_pnl])
  expect_equal(log[cutoff == "picked", test_net_pnl], summary[strategy %in% filtered_name(all_signals), net_pnl])
  # the daily profits behind the overfitting check add up to the logged totals
  days <- targets::tar_read(trial_days)
  expect_equal(days[, sum(pnl), by = strategy]$V1, log$test_net_pnl)
  expect_equal(days[, unique(strategy)], log$config_hash)
  checked <- fread("output/raw/overfit.csv")
  expect_equal(c(checked$trials, checked$logged_trials, checked$splits), c(24, 24, 6))
  expect_equal(nrow(fread("output/raw/overfit_splits.csv")), 6)
  # throw the whole cache away so every step really runs again
  targets::tar_destroy(ask = FALSE)
  expect_true("trial_log" %in% run_pipeline())
  expect_identical(readLines(path), first)
  # one signal with a new setting is six more
  edit_config("signals", "same_hour_last_week", list(days_back = 6L))
  run_pipeline()
  second <- readLines(path)
  expect_length(second, 1 + 24 + 6)
  expect_identical(head(second, 25), first)
  expect_equal(unique(read_trial_log(path)[25:30, signal]), "same_hour_last_week")
  # and the correction in the results counts the old six too
  expect_equal(summary$trials, rep(c(24, NA), c(8, 2)))
  expect_equal(fread("output/raw/summary.csv")$trials, rep(c(30, NA), c(8, 2)))
  # only 24 setups are in this run but the log knows about 30
  expect_equal(unlist(fread("output/raw/overfit.csv")[, .(trials, logged_trials)], use.names = FALSE), c(24, 30))
  # going back to the old setting is nothing new
  edit_config("signals", "same_hour_last_week", list(days_back = 7L))
  run_pipeline()
  expect_identical(readLines(path), second)
})
