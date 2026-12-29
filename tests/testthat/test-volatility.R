test_that("volatility is the sample standard deviation of the known days", {
  prices <- flat_prices("2024-06-01", 5)
  # spreads of 2 then 4 then 9 and then two days nobody knows yet on june 5
  prices[, dam := rt + c(2, 4, 9, 500, -500)[mday(delivery_date)]]
  v <- volatility_for(prices)
  # mean 5 so the gaps are -3 -1 4 and their squares add to 26 over 2
  expect_equal(unique(v[delivery_date == as.Date("2024-06-05"), volatility]), sqrt(13))
  # june 4 only knows 2 and 4 so 1 + 1 over 1
  expect_equal(unique(v[delivery_date == as.Date("2024-06-04"), volatility]), sqrt(2))
  # june 3 knows one day which is under the minimum of two
  expect_true(all(is.na(v[delivery_date <= as.Date("2024-06-03"), volatility])))
  expect_equal(nrow(v), nrow(prices))
})

test_that("each zone and hour has its own volatility", {
  prices <- flat_prices("2024-06-01", 4, zones = c("WEST", "NORTH"))
  # only 5 pm in north moves and by 10
  prices[zone == "NORTH" & hour_local == 17L & mday(delivery_date) == 2, dam := 40]
  v <- volatility_for(prices)[delivery_date == as.Date("2024-06-04")]
  # 0 and 10 sit 5 either side of the mean so 50 over 1
  expect_equal(v[zone == "NORTH" & hour_local == 17L, volatility], sqrt(50))
  expect_equal(unique(v[!(zone == "NORTH" & hour_local == 17L), volatility]), 0)
})

test_that("a real march hour matches a plain sd of the committed prices", {
  prices <- sample_prices()
  v <- volatility_for(prices, 7, 3)[delivery_date == as.Date("2024-03-20") & hour_local == 17L & zone == "N.Y.C."]
  # march 12 to 18 at 5 pm copied from the file
  dart <- c(8.30, 5.87, 4.99, 3.45, 3.97, -0.03, 4.08)
  expect_equal(prices[zone == "N.Y.C." & hour_local == 17L & delivery_date %between% c("2024-03-12", "2024-03-18"), round(dam - rt, 2)], dart)
  expect_equal(v$volatility, sd(dart))
})

test_that("both 1 am rows in november share a volatility and count as one day", {
  prices <- flat_prices("2024-11-01", 6)[hour_local == 1L]
  prices[delivery_date == as.Date("2024-11-02"), dam := 32]
  # 2 and 6 average to 4 on the long day
  prices[delivery_date == as.Date("2024-11-03"), dam := c(32, 36)]
  v <- volatility_for(prices)
  expect_equal(v[delivery_date == as.Date("2024-11-03"), .N], 2)
  # 0 2 4 has mean 2 so 4 + 0 + 4 over 2
  expect_equal(v[delivery_date == as.Date("2024-11-05"), volatility], 2)
})

test_that("volatility does not depend on row order", {
  prices <- sample_prices()
  set.seed(5)
  expect_identical(volatility_for(prices[sample(.N)], 7, 3), volatility_for(prices, 7, 3))
})

test_that("prices after the deadline cannot move volatility and earlier ones do", {
  prices <- sample_prices()
  for (i in seq_along(leakage_days)) {
    day <- leakage_days[i]
    on_day <- function(p, ...) volatility_for(p, 7, 3, ...)[delivery_date == day, volatility]
    before <- on_day(prices)
    expect_identical(on_day(wreck_late_prices(prices, day)), before)
    # one known day moved by 1000 has to show
    known <- copy(prices)[delivery_date == day - 3L, dam := dam + 1000]
    expect_true(all(on_day(known) > before))
  }
})

test_that("the leakage check catches volatility that peeks", {
  sql <- readLines(repo_path("sql", "volatility.sql"))
  guard <- grepl("h.available_at <= t.bid_deadline", sql, fixed = TRUE)
  expect_equal(sum(guard), 1)
  peeking <- withr::local_tempfile(lines = sql[!guard], fileext = ".sql")
  prices <- sample_prices()
  day <- as.Date("2024-03-20")
  before <- volatility_for(prices, 7, 3, peeking)[delivery_date == day, volatility]
  after <- volatility_for(wreck_late_prices(prices, day), 7, 3, peeking)[delivery_date == day, volatility]
  expect_true(all(before != after))
})

test_that("both sides go flat above the cutoff", {
  # at the cutoff still trades and unknown volatility does not
  expect_equal(stand_aside(c(1, -1, 1, -1, 1), c(2, 3, 3.01, 50, NA), 3), c(1, -1, 0, 0, 0))
  # no filter keeps everything even with no history
  expect_equal(stand_aside(c(1, -1), c(50, NA), Inf), c(1, -1))
})

test_that("the cutoff is a volatility seen in training", {
  # sorted 1 2 3 10 so half is the second and three quarters is the third
  expect_equal(training_cutoff(c(10, 2, NA, 1, 3), 0.5), 2)
  expect_equal(training_cutoff(c(10, 2, NA, 1, 3), 0.75), 3)
  # keeping all of training still means no cutoff
  expect_equal(training_cutoff(c(10, 2, NA, 1, 3), 1), Inf)
  expect_equal(training_cutoff(NA_real_, 0.5), Inf)
})

test_that("cutoff pick takes the best sharpe and filters less on a tie", {
  scores <- function(sharpe) data.table(cutoff_quantile = c(0.5, 0.75, 1), train_sharpe = sharpe)
  expect_equal(pick_cutoff(scores(c(1, 3, 2))), 0.75)
  expect_equal(pick_cutoff(scores(c(3, 3, 2))), 0.75)
  expect_equal(pick_cutoff(scores(c(0, 0, 0))), 1)
  expect_equal(pick_cutoff(scores(rep(NA_real_, 3))), 1)
})

# one hour a day with four training days then a gap then three test days
filter_example <- function() {
  days <- as.Date("2024-01-01") + 0:7
  # spreads less the 0.50 cost make training pnl 1 2 1 -21
  spread <- c(1.5, 2.5, 1.5, -20.5, 0, 4, 4, 4)
  table <- data.table(
    strategy = "toy", delivery_date = days, hour_local = 1L, occurrence = 1L, zone = "WEST",
    dam = 30 + spread, rt = 30, signal = 5
  )
  volatility <- table[, .(delivery_date, hour_local, occurrence, zone)]
  volatility[, volatility := c(1, 2, 3, 10, 99, 3, 3.01, NA)]
  folds <- make_folds("2024-01-01", "2024-01-08", train_days = 4, test_days = 3, embargo_days = 1)
  # a finished first pass that settled on trading everything
  run <- list(positions = data.table(fold = 1L, threshold = 0))
  list(table = table, volatility = volatility, folds = folds, run = run)
}

filter_toy <- function(x) filter_signal(x$table, x$volatility, x$run, x$folds, c(0.5, 0.75, 1), 1, 0.5)

test_that("the whole filter matches a hand worked example", {
  out <- filter_toy(filter_example())
  expect_equal(out$trials$cutoff, c(2, 3, Inf))
  # cutoff 2 leaves 1 2 0 0 with mean 0.75 and variance 2.75 / 3
  # cutoff 3 leaves 1 2 1 0 with mean 1 and variance 2 / 3
  # no cutoff has 1 2 1 -21 with mean -4.25 and squared gaps adding to 374.75
  by_hand <- c(0.75 / sqrt(2.75 / 3), 1 / sqrt(2 / 3), -4.25 / sqrt(374.75 / 3)) * sqrt(365)
  expect_equal(out$trials$train_sharpe, by_hand)
  expect_equal(out$trials$chosen, c(FALSE, TRUE, FALSE))
  # test volatility is 3 then 3.01 then unknown so only the first day trades
  expect_equal(out$positions$position_mw, c(1, 0, 0))
  expect_equal(out$positions$cutoff, c(3, 3, 3))
  expect_equal(unique(out$positions$strategy), "toy_filtered")
})

test_that("nothing outside the training days can move the cutoff", {
  x <- filter_example()
  before <- filter_toy(x)
  later <- x$table$delivery_date > x$folds$train_end
  x$table[later, `:=`(rt = rt + 1000, signal = -signal)]
  x$volatility[later, volatility := 1000]
  after <- filter_toy(x)
  expect_equal(after$trials, before$trials)
  expect_equal(after$positions$cutoff, before$positions$cutoff)
  # the new volatility is over the old cutoff so every test day stands aside
  expect_equal(after$positions$position_mw, c(0, 0, 0))
  # and a training day does move it
  x <- filter_example()
  x$volatility[3, volatility := 4]
  expect_equal(unique(filter_toy(x)$positions$cutoff), 4)
})

test_that("filtering only ever removes trades and leaves the rest as they were", {
  prices <- sample_prices()
  spec <- declared_signals(read_config(repo_path("config-extract.yml"))$signals)$lagged_dart
  table <- build_signal(spec, prices, 5, repo_path(spec$sql))
  folds <- make_folds("2024-03-01", "2024-03-31", 14, 5, 2)
  run <- backtest_signal(table, folds, c(0, 1), 1, 0.4)
  volatility <- volatility_for(prices, 7, 3)
  # shuffled to check the lookup goes by key and not by position
  set.seed(6)
  half <- filter_signal(table, volatility[sample(.N)], run, folds, c(0.5, 1), 1, 0.4)
  kept <- half$positions$position_mw != 0
  expect_equal(half$positions$position_mw[kept], run$positions$position_mw[kept])
  expect_equal(half$positions$threshold, run$positions$threshold)
  # the no filter choice alone gives back the first pass
  none <- filter_signal(table, volatility, run, folds, 1, 1, 0.4)
  expect_equal(none$positions$position_mw, run$positions$position_mw)
  expect_equal(none$trials$train_sharpe, run$trials[chosen == TRUE, train_sharpe])
  expect_error(filter_signal(table, volatility[-1], run, folds, 1, 1, 0.4), "row for row")
})
