# same two joins as the pipeline so a leak in either one shows
signal_on <- function(spec, prices, forecasts, day, sql_path = repo_path(spec$sql), join = bid_forecasts_for) {
  bids <- prices[, .(delivery_date, hour_local, occurrence, zone)]
  rows <- signal_input(spec, prices, join(bids, forecasts))
  table <- build_signal(spec, rows, 5, sql_path)
  # train on everything up to the usual two day gap so a model that peeks shows too
  fold <- data.table(fold = 1L, train_start = min(prices$delivery_date), train_end = day - 3L, test_start = day, test_end = day)
  fit_signal(spec, table, fold)$table[delivery_date == day]
}

# push every forecast saved after the deadline far up in one zone and far down in the other
wreck_late_forecasts <- function(forecasts, day) {
  copy(forecasts)[saved_at > bid_deadline(day), load_mw := load_mw * fifelse(zone == "WEST", 3, 0.2)]
}

# new signals are picked up from the registry without touching these two tests
for (spec in sample_specs()) {
  test_that(paste("nothing published after the deadline can move", spec$name), {
    prices <- sample_prices()
    forecasts <- sample_forecasts()
    sides <- c()
    for (i in seq_along(leakage_days)) {
      day <- leakage_days[i]
      before <- signal_on(spec, prices, forecasts, day)
      after <- signal_on(spec, wreck_late_prices(prices, day), wreck_late_forecasts(forecasts, day), day)
      expect_identical(after$signal, before$signal)
      expect_identical(signal_to_position(after$signal, 1), signal_to_position(before$signal, 1))
      # ridge has its first full features on march 9 so only the last two days leave it something to fit on
      expect_equal(all(is.na(before$signal)), spec$name == "ridge" && i <= 2)
      sides <- c(sides, signal_to_position(before$signal, 0))
    }
    # both sides are traded so the check is not passing on a constant
    # over all four days since a cold day can lift the forecast in every hour
    expect_true(all(c(-1, 1) %in% sides))
  })

  test_that(paste("inputs known in time do move", spec$name), {
    # without this the leakage test could pass on a signal that ignores everything
    prices <- sample_prices()
    forecasts <- sample_forecasts()
    for (i in seq_along(leakage_days)) {
      day <- leakage_days[i]
      before <- signal_on(spec, prices, forecasts, day)$signal
      new_prices <- copy(prices)[delivery_date <= day - 2L, dam := dam * 2 + 7]
      # only the forecasts for this day so the change from last week has to move
      new_forecasts <- copy(forecasts)[saved_at <= bid_deadline(day) & delivery_date == day, load_mw := load_mw * 1.5]
      after <- signal_on(spec, new_prices, new_forecasts, day)$signal
      expect_true(all(after[!is.na(before)] != before[!is.na(before)]))
    }
  })
}

test_that("the leakage check catches a signal that peeks", {
  spec <- sample_specs()$lagged_dart
  sql <- readLines(repo_path(spec$sql))
  # same query without the published in time rule so the day before delivery gets in
  guard <- grepl("h.available_at <= t.bid_deadline", sql, fixed = TRUE)
  expect_equal(sum(guard), 1)
  peeking <- withr::local_tempfile(lines = sql[!guard], fileext = ".sql")
  prices <- sample_prices()
  day <- as.Date("2024-03-20")
  before <- signal_on(spec, prices, sample_forecasts(), day, peeking)
  after <- signal_on(spec, wreck_late_prices(prices, day), sample_forecasts(), day, peeking)
  expect_true(all(before$signal != after$signal))
})

test_that("the leakage check catches a forecast that peeks", {
  spec <- sample_specs()$forecast_change
  sql <- readLines(repo_path("sql", "bid_forecast.sql"))
  rule <- "b.bid_deadline >= v.saved_at"
  expect_equal(sum(grepl(rule, sql, fixed = TRUE)), 1)
  # a deadline one day too late lets in the file named for the delivery day itself
  late_sql <- withr::local_tempfile(
    lines = sub(rule, "b.bid_deadline + interval 1 day >= v.saved_at", sql, fixed = TRUE), fileext = ".sql"
  )
  peek <- function(bids, forecasts) join_bid_forecasts(bids, forecasts, 5, late_sql)
  day <- as.Date("2024-03-20")
  forecasts <- sample_forecasts()
  before <- signal_on(spec, sample_prices(), forecasts, day, join = peek)
  after <- signal_on(spec, sample_prices(), wreck_late_forecasts(forecasts, day), day, join = peek)
  expect_true(all(before$signal != after$signal))
})

test_that("same hour last week is the spread seven days back", {
  prices <- flat_prices("2024-06-01", 9)
  # spread is ten times the day of june plus the hour
  prices[, dam := rt + 10 * mday(delivery_date) + hour_local]
  s <- last_week_for(prices)
  # june 8 at 5 pm looks at june 1 at 5 pm so 10 + 17
  expect_equal(s[delivery_date == as.Date("2024-06-08") & hour_local == 17L, signal], 27)
  # june 9 at midnight looks at june 2 so 20 + 0
  expect_equal(s[delivery_date == as.Date("2024-06-09") & hour_local == 0L, signal], 20)
  # june 7 would need may 31
  expect_true(all(is.na(s[delivery_date <= as.Date("2024-06-07"), signal])))
  expect_equal(nrow(s), nrow(prices))
})

test_that("a real march hour matches the committed prices", {
  prices <- sample_prices()
  s <- last_week_for(prices)[delivery_date == as.Date("2024-03-20") & hour_local == 17L & zone == "N.Y.C."]
  # march 13 at 5 pm was 23.93 day ahead and 18.06 real time
  expect_equal(s$signal, 5.87)
})

test_that("a day that is not published yet gives no signal", {
  prices <- flat_prices("2024-06-01", 5, dam = 33)
  # one day back is still being priced when bids are due
  expect_true(all(is.na(last_week_for(prices, 1)$signal)))
  # two days back is the newest that can be used
  two <- last_week_for(prices, 2)
  expect_equal(unique(two[delivery_date >= as.Date("2024-06-03"), signal]), 3)
})

test_that("last week works across both clock changes", {
  spring <- last_week_for(flat_prices("2024-03-10", 8, dam = 32))[delivery_date == as.Date("2024-03-17")]
  # 2 am did not happen on march 10 so there is nothing to copy a week later
  expect_equal(spring[is.na(signal), hour_local], 2L)
  expect_equal(nrow(spring), 24)

  prices <- flat_prices("2024-10-27", 15)
  prices[delivery_date == as.Date("2024-10-27") & hour_local == 1L, dam := 35]
  prices[delivery_date == as.Date("2024-11-03") & hour_local == 1L, dam := c(32, 36)]
  s <- last_week_for(prices)[hour_local == 1L]
  # both 1 am rows on november 3 copy the single one on october 27
  expect_equal(s[delivery_date == as.Date("2024-11-03"), signal], c(5, 5))
  # a week later the two rows average to (2 + 6) / 2
  expect_equal(s[delivery_date == as.Date("2024-11-10"), signal], 4)
})

test_that("last week does not depend on row order", {
  prices <- sample_prices()
  set.seed(4)
  expect_identical(last_week_for(prices[sample(.N)])$signal, last_week_for(prices)$signal)
})

test_that("forecast change is the percent move from seven days back with the sign flipped", {
  rows <- flat_prices("2024-06-01", 9)[, load_mw := 1000]
  # june 8 is up from 1000 to 1100 so real time should rise and the trade is to buy
  rows[delivery_date == as.Date("2024-06-08"), load_mw := 1100]
  # june 2 was 800 and june 9 is 600 so load is down 200 out of 800
  rows[delivery_date == as.Date("2024-06-02"), load_mw := 800]
  rows[delivery_date == as.Date("2024-06-09"), load_mw := 600]
  s <- change_for(rows)
  expect_equal(unique(s[delivery_date == as.Date("2024-06-08"), signal]), -10)
  expect_equal(unique(s[delivery_date == as.Date("2024-06-09"), signal]), 25)
  expect_equal(signal_to_position(c(-10, 25), 5), c(-1, 1))
  # june 7 would need may 31
  expect_true(all(is.na(s[delivery_date <= as.Date("2024-06-07"), signal])))
  expect_equal(nrow(s), nrow(rows))
})

test_that("forecast change lines up each hour and zone with itself", {
  rows <- flat_prices("2024-06-01", 8, zones = c("WEST", "NORTH"))
  # the first week is 100 plus the hour and north is ten times that
  rows[, load_mw := (100 + hour_local) * fifelse(zone == "NORTH", 10, 1)]
  # five mw more in both zones a week later
  rows[delivery_date == as.Date("2024-06-08"), load_mw := load_mw + 5]
  s <- change_for(rows)[delivery_date == as.Date("2024-06-08")]
  # midnight is 100 to 105 in west and 1000 to 1005 in north
  expect_equal(s[hour_local == 0L & zone == "WEST", signal], -5)
  expect_equal(s[hour_local == 0L & zone == "NORTH", signal], -0.5)
  # 8 pm in west is 120 to 125
  expect_equal(s[hour_local == 20L & zone == "WEST", signal], -100 * 5 / 120)
})

test_that("real march forecasts give the change worked by hand", {
  s <- signal_on(sample_specs()$forecast_change, sample_prices(), sample_forecasts(), as.Date("2024-03-20"))
  # 5 pm in new york city was 5562 in the march 19 file and 5444 a week before in the march 12 file
  expect_equal(s[hour_local == 17L & zone == "N.Y.C.", signal], -100 * 118 / 5444)
  # west was 1761 against 1594
  expect_equal(s[hour_local == 17L & zone == "WEST", signal], -100 * 167 / 1594)
})

test_that("a missing forecast on either side means no trade", {
  rows <- flat_prices("2024-06-01", 9)[, load_mw := 1000 + as.integer(delivery_date) %% 7 + hour_local]
  rows[delivery_date == as.Date("2024-06-01"), load_mw := NA]
  rows[delivery_date == as.Date("2024-06-09"), load_mw := NA]
  s <- change_for(rows)[delivery_date >= as.Date("2024-06-08")]
  expect_true(all(is.na(s$signal)))
  expect_equal(signal_to_position(s$signal, 0), rep(0, 48))
})

test_that("forecast change works across both clock changes", {
  spring <- change_for(flat_prices("2024-03-10", 8)[, load_mw := 1000])[delivery_date == as.Date("2024-03-17")]
  # 2 am did not happen on march 10
  expect_equal(spring[is.na(signal), hour_local], 2L)

  rows <- flat_prices("2024-10-27", 15)[, load_mw := 1000]
  rows[delivery_date == as.Date("2024-11-03") & hour_local == 1L, load_mw := c(900, 1600)]
  s <- change_for(rows)[hour_local == 1L]
  # each 1 am row has its own forecast against the one from october 27
  expect_equal(s[delivery_date == as.Date("2024-11-03"), signal], c(10, -60))
  # a week later it is 1000 against the average of 900 and 1600 which is 1250
  expect_equal(s[delivery_date == as.Date("2024-11-10"), signal], 20)
})

test_that("only signals that declare the forecast can see it", {
  prices <- flat_prices("2024-06-01", 3)
  loads <- copy(prices)[, load_mw := 1000]
  specs <- sample_specs()
  for (spec in specs) {
    expect_equal("load_mw" %in% names(signal_input(spec, prices, loads)), spec$name %in% c("forecast_change", "ridge"))
  }
  expect_error(signal_input(specs$forecast_change, prices, loads[-1]), "row for row")
})

test_that("a signal has to be declared fully before it can run", {
  good <- read_config(repo_path("config.yml"))$signals
  expect_equal(declared_signals(good)$same_hour_last_week$settings, list(days_back = 7L))
  expect_error(declared_signals(good["lagged_dart"]), "same_hour_last_week")
  expect_error(declared_signals(c(good, list(lucky = list(x = 1)))), "lucky")
  expect_error(declared_signals(c(good, good["lagged_dart"])), "twice")
  expect_error(declared_signals(modifyList(good, list(lagged_dart = list(min_days = NULL)))), "exactly")
  # two values would be a search over settings
  expect_error(declared_signals(modifyList(good, list(same_hour_last_week = list(days_back = c(7, 14))))), "one whole number")
  expect_error(declared_signals(modifyList(good, list(same_hour_last_week = list(days_back = 6.5)))), "one whole number")
  # lambda is the one list allowed since the validation days pick from it
  expect_equal(declared_signals(good)$ridge$settings$lambdas, c(0.01, 0.1, 1, 10, 100))
  expect_error(declared_signals(modifyList(good, list(ridge = list(lambdas = c(1, 1))))), "different numbers")
  expect_error(declared_signals(modifyList(good, list(ridge = list(lambdas = c(0, 1))))), "above 0")
  expect_error(declared_signals(modifyList(good, list(ridge = list(validate_days = c(30, 60))))), "one whole number")
})

test_that("declared order does not follow the yaml", {
  good <- read_config(repo_path("config.yml"))$signals
  expect_identical(declared_signals(rev(good)), declared_signals(good))
})

test_that("every signal goes through the same walk forward and keeps its name", {
  prices <- sample_prices()
  folds <- make_folds("2024-03-01", "2024-03-31", 14, 5, 2)
  loads <- bid_forecasts_for(prices[, .(delivery_date, hour_local, occurrence, zone)], sample_forecasts())
  for (spec in sample_specs()) {
    table <- build_signal(spec, signal_input(spec, prices, loads), 5, repo_path(spec$sql))
    table <- fit_signal(spec, table, folds)$table
    named <- backtest_signal(table, folds, c(0, 1, Inf), 1, 0.4)
    plain <- run_walkforward(table, folds, c(0, 1, Inf), 1, 0.4)
    expect_equal(unique(named$trials$strategy), spec$name)
    expect_equal(unique(named$positions$strategy), spec$name)
    expect_equal(named$trials[, !"strategy"], plain$trials)
    expect_equal(named$positions, plain$positions)
  }
})
