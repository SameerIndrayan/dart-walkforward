sample_prices <- function() read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))
# the settings the sample run uses
sample_specs <- function() declared_signals(read_config(repo_path("config-extract.yml"))$signals)

signal_on <- function(spec, prices, day, sql_path = repo_path(spec$sql)) {
  build_signal(spec, prices, 5, sql_path)[delivery_date == day]
}

# wreck everything from the day before delivery onward since none of it is out at 5 am
wreck_late_prices <- function(prices, day) {
  copy(prices)[delivery_date >= day - 1L, `:=`(dam = dam + 500, rt = rt - 900)]
}

# march 12 has the 23 hour day in its history and the 17th has it exactly a week back
leakage_days <- as.Date(c("2024-03-12", "2024-03-17", "2024-03-20", "2024-03-31"))

# new signals are picked up from the registry without touching these two tests
for (spec in sample_specs()) {
  test_that(paste("prices published after the deadline cannot move", spec$name), {
    prices <- sample_prices()
    for (i in seq_along(leakage_days)) {
      day <- leakage_days[i]
      before <- signal_on(spec, prices, day)
      after <- signal_on(spec, wreck_late_prices(prices, day), day)
      expect_identical(after$signal, before$signal)
      expect_identical(signal_to_position(after$signal, 1), signal_to_position(before$signal, 1))
      # both sides are traded so the check is not passing on a constant
      expect_true(all(c(-1, 1) %in% signal_to_position(before$signal, 0)))
    }
  })

  test_that(paste("prices known in time do move", spec$name), {
    # without this the leakage test could pass on a signal that ignores everything
    prices <- sample_prices()
    for (i in seq_along(leakage_days)) {
      day <- leakage_days[i]
      before <- signal_on(spec, prices, day)$signal
      after <- signal_on(spec, copy(prices)[delivery_date <= day - 2L, dam := dam * 2 + 7], day)$signal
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
  before <- signal_on(spec, prices, day, peeking)
  after <- signal_on(spec, wreck_late_prices(prices, day), day, peeking)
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
})

test_that("declared order does not follow the yaml", {
  good <- read_config(repo_path("config.yml"))$signals
  expect_identical(declared_signals(rev(good)), declared_signals(good))
})

test_that("every signal goes through the same walk forward and keeps its name", {
  prices <- sample_prices()
  folds <- make_folds("2024-03-01", "2024-03-31", 14, 5, 2)
  for (spec in sample_specs()) {
    table <- build_signal(spec, prices, 5, repo_path(spec$sql))
    named <- backtest_signal(table, folds, c(0, 1, Inf), 1, 0.4)
    plain <- run_walkforward(table, folds, c(0, 1, Inf), 1, 0.4)
    expect_equal(unique(named$trials$strategy), spec$name)
    expect_equal(unique(named$positions$strategy), spec$name)
    expect_equal(named$trials[, !"strategy"], plain$trials)
    expect_equal(named$positions, plain$positions)
  }
})
