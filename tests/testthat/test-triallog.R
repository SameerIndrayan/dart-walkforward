trials_from_config <- function(path, cfg = read_config(repo_path(path))) {
  last <- seq(as.Date(cfg$data$last_month), by = "month", length.out = 2)[2] - 1
  w <- cfg$walkforward
  folds <- make_folds(cfg$data$first_month, last, w$train_days, w$test_days, w$embargo_days)
  rbindlist(lapply(declared_signals(cfg$signals), function(spec) {
    list_trials(spec, folds, cfg$data$zones, cfg$timing, w, cfg$volatility_filter, cfg$execution)
  }))
}

# one hour a day with four training days then a gap then three test days
trial_example <- function() {
  table <- data.table(
    strategy = "toy", delivery_date = as.Date("2024-01-01") + 0:7, hour_local = 1L, occurrence = 1L, zone = "WEST",
    # less the 0.50 cost these pay -1 2 -1 1 in training and 3 1 -2 in the test
    dam = 30 + c(-0.5, 2.5, -0.5, 1.5, 0, 3.5, 1.5, -1.5), rt = 30,
    signal = c(1, 3, 1, 3, 3, 1, 3, 3)
  )
  volatility <- table[, .(delivery_date, hour_local, occurrence, zone)][, volatility := c(1, 2, 3, 4, 9, 5, 1, 9)]
  folds <- make_folds("2024-01-01", "2024-01-08", train_days = 4, test_days = 3, embargo_days = 1)
  walkforward <- list(train_days = 4, test_days = 3, embargo_days = 1, thresholds = c(0, 2, Inf))
  volatility_filter <- list(lookback_days = 3, min_days = 2, cutoff_quantiles = c(0.5, 1))
  run <- backtest_signal(table, folds, walkforward$thresholds, 1, 0.5)
  filtered <- filter_signal(table, volatility, run, folds, volatility_filter$cutoff_quantiles, 1, 0.5)
  trials <- list_trials(
    list(name = "toy", settings = list(days_back = 7)), folds, "WEST", list(bid_deadline_hour = 5),
    walkforward, volatility_filter, list(position_mw = 1, cost_per_mwh = 0.5)
  )
  score_trials(trials, run, filtered, 1, 0.5)
}

test_that("the study has 40 trials and every one is in the committed log", {
  trials <- trials_from_config("config.yml")
  # five thresholds and the picked one then three real cutoffs and the picked one
  expect_equal(trials[, .N, by = signal]$N, rep(5 + 1 + 3 + 1, 4))
  expect_equal(count_trials(trials), 40)
  # change config.yml without running and committing the log and this fails
  log <- read_trial_log(repo_path("data", "trial_log.csv"))
  expect_equal(setdiff(trials$config_hash, log$config_hash), character(0))
  # the hash can be worked out again from the row itself
  expect_equal(hash_trials(log), log$config_hash)
})

test_that("every number in a trial row matches a hand worked example", {
  rows <- trial_example()
  expect_equal(rows$threshold, c("0", "2", "Inf", "picked", "picked", "picked"))
  expect_equal(rows$cutoff, c("none", "none", "none", "none", "0.5", "picked"))
  # threshold 0 trades every day and threshold 2 skips the days with a signal of 1
  # cutoff 0.5 keeps volatility up to 2 so only the middle test day is left
  expect_equal(rows$test_net_pnl, c(3 + 1 - 2, 1 - 2, 0, 1 - 2, 1, 1 - 2))
  expect_equal(rows$test_mwh, c(3, 2, 0, 2, 1, 2))
  expect_equal(rows$test_net_per_mwh, c(2 / 3, -1 / 2, NA, -1 / 2, 1, -1 / 2))
  # -1 2 -1 1 has mean 0.25 and sd 1.5
  # 0 2 0 1 has mean 0.75 and variance 2.75 / 3
  # 0 2 0 0 has mean 0.5 and sd 1
  two <- 0.75 / sqrt(2.75 / 3)
  expect_equal(rows$train_sharpe, c(0.25 / 1.5, two, 0, two, 0.5, two) * sqrt(365))
  # test days of 3 1 -2 have mean 2/3 and squared gaps adding to 38/3
  expect_equal(rows$test_sharpe[1], (2 / 3) / sqrt(38 / 3 / 2) * sqrt(365))
  expect_equal(rows$test_days, rep(3, 6))
  expect_equal(rows$folds, rep(1, 6))
})

test_that("a fixed choice scores the same as a backtest that had no other choice", {
  prices <- sample_prices()
  cfg <- read_config(repo_path("config-extract.yml"))
  spec <- declared_signals(cfg$signals)$lagged_dart
  table <- build_signal(spec, prices, 5, repo_path(spec$sql))
  folds <- make_folds("2024-03-01", "2024-03-31", 14, 5, 2)
  expect_gt(nrow(folds), 1)
  volatility <- volatility_for(prices, 7, 3)
  run <- backtest_signal(table, folds, cfg$walkforward$thresholds, 1, 0.3833)
  filtered <- filter_signal(table, volatility, run, folds, cfg$volatility_filter$cutoff_quantiles, 1, 0.3833)
  trials <- list_trials(spec, folds, cfg$data$zones, cfg$timing, cfg$walkforward, cfg$volatility_filter, cfg$execution)
  rows <- score_trials(trials, run, filtered, 1, 0.3833)
  pnl <- function(out) sum(daily_pnl(out$positions, out$positions$position_mw, 0.3833)$pnl)
  for (th in c(0, 1, 2, 5)) {
    alone <- backtest_signal(table, folds, th, 1, 0.3833)
    row <- rows[threshold == number_text(th)]
    expect_equal(row$test_net_pnl, pnl(alone))
    expect_equal(row$train_sharpe, mean(alone$trials$train_sharpe))
  }
  for (q in c(0.5, 0.75, 0.9)) {
    alone <- filter_signal(table, volatility, run, folds, q, 1, 0.3833)
    row <- rows[cutoff == number_text(q)]
    expect_equal(row$test_net_pnl, pnl(alone))
    expect_equal(row$train_sharpe, mean(alone$trials$train_sharpe))
  }
})

test_that("the hash follows the settings and not how they are written", {
  # 28L from yaml and 28 from code in another order are the same setup
  expect_equal(
    settings_text(list(min_days = 14L, lookback_days = 28L, zones = c("WEST", "NORTH"))),
    settings_text(list(zones = list("NORTH", "WEST"), lookback_days = 28, min_days = 14))
  )
  expect_equal(settings_text(list(b = c(1, 0.5, Inf), a = 7L)), "a=7; b=0.5|1|Inf")
  cfg <- read_config(repo_path("config.yml"))
  before <- trials_from_config(cfg = cfg)
  new_after <- function(section, key, value) {
    cfg[[section]][[key]] <- value
    after <- trials_from_config(cfg = cfg)
    after[!config_hash %in% before$config_hash, .N]
  }
  # a new cost touches everything
  expect_equal(new_after("execution", "cost_per_mwh", 0.5), 40)
  # one more threshold is itself plus the five rows per signal that pick one
  expect_equal(new_after("walkforward", "thresholds", c(0, 1, 2, 3, 5, Inf)), 4 * (1 + 5))
  # the filter window only reaches the four filtered rows
  expect_equal(new_after("volatility_filter", "lookback_days", 14), 4 * 4)
  # one signal leaves the other three alone
  expect_equal(new_after("signals", "same_hour_last_week", list(days_back = 14)), 10)
  # a longer study is a new window
  expect_equal(new_after("data", "last_month", "2024-11-01"), 40)
})

test_that("logging twice adds nothing and old lines are never touched", {
  path <- withr::local_tempfile(fileext = ".csv")
  rows <- trial_example()
  append_trials(rows, path, as.Date("2024-02-01"))
  first <- readLines(path)
  expect_length(first, 1 + 6)
  append_trials(rows, path, as.Date("2024-02-02"))
  expect_identical(readLines(path), first)
  # noise in the last digits is still the same result
  append_trials(copy(rows)[, test_net_pnl := test_net_pnl + 1e-9], path, as.Date("2024-02-02"))
  expect_identical(readLines(path), first)
  # a bug fix that moves one result keeps the old row and adds a second one
  fixed <- copy(rows)[1, test_net_pnl := 2.5]
  append_trials(fixed, path, as.Date("2024-02-03"))
  after <- readLines(path)
  expect_identical(head(after, 7), first)
  expect_length(after, 8)
  log <- read_trial_log(path)
  expect_equal(log[config_hash == rows$config_hash[1], test_net_pnl], c(2, 2.5))
  # but it is still six setups
  expect_equal(count_trials(log), 6)
  # both versions are known now
  append_trials(rows, path)
  append_trials(fixed, path)
  expect_identical(readLines(path), after)
})

test_that("a log that cannot be trusted stops the run", {
  path <- withr::local_tempfile(lines = c("signal,sharpe", "a,1"), fileext = ".csv")
  rows <- trial_example()
  expect_error(append_trials(rows, path), "different columns")
  expect_equal(readLines(path), c("signal,sharpe", "a,1"))
  expect_error(append_trials(rbind(rows, rows[1]), path), "same settings")
})
