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
