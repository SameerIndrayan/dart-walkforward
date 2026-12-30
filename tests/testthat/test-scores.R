# 21 hours without a trade after the three that matter
quiet <- strrep(".", 21)

# written on three nights with a sale and a buy in west and nothing in north
scored_ledger <- function(env = parent.frame(), days = c("2026-12-31", "2027-01-01", "2027-01-02")) {
  path <- file.path(withr::local_tempdir(.local_envir = env), "ledger.csv")
  for (day in days) {
    append_ledger(toy_positions(day, paste0(c("S.B", "..."), quiet)), path, ny_time(paste(as.Date(day) - 1L, "01:15:00")))
  }
  path
}

# day ahead is 40 30 20 and real time 30 50 35 in the first three hours
known_prices <- function(first = "2026-12-31", days = 1) {
  prices <- flat_prices(first, days, zones = c("NORTH", "WEST"))
  prices[hour_local == 0, `:=`(dam = 40, rt = 30)]
  prices[hour_local == 1, `:=`(dam = 30, rt = 50)]
  prices[hour_local == 2, `:=`(dam = 20, rt = 35)][]
}

scores_of <- function(path) read_scores(read_ledger(path), ledger_scores_path(path))

test_that("a score matches one worked out by hand", {
  path <- scored_ledger()
  expect_equal(append_scores(known_prices(), path, 0.3833, ny_time("2027-01-01 01:15:00")), 2)
  out <- scores_of(path)
  expect_equal(out$row, c("1", "2"))
  expect_equal(out$scored_at, rep("2027-01-01T06:15:00Z", 2))
  # the sale earns 40 - 30 and the buy earns 35 - 20 and the hour between is not traded
  expect_equal(out$gross_pnl, c(25, 0))
  expect_equal(out$mwh, c(2, 0))
  # 25 - 2 * 0.3833
  expect_equal(out$net_pnl, c(24.2334, 0))
})

test_that("scoring never touches the ledger or its tip file", {
  path <- scored_ledger()
  files <- c(path, ledger_tip_path(path))
  before <- tools::md5sum(files)
  append_scores(known_prices(days = 3), path, 0.3833, ny_time("2027-01-03 00:00:00"))
  expect_equal(nrow(scores_of(path)), 6)
  expect_equal(tools::md5sum(files), before)
  expect_equal(ledger_problems(path), character())
})

test_that("rows stay pending until the day is over and both prices are out", {
  path <- scored_ledger()
  score <- function(prices, time) append_scores(prices, path, 0.3833, ny_time(time))
  # one second before midnight even with every price at hand
  expect_equal(score(known_prices(), "2026-12-31 23:59:59"), 0)
  expect_false(file.exists(ledger_scores_path(path)))
  night <- "2027-01-01 01:15:00"
  expect_equal(score(known_prices()[, rt := NA_real_], night), 0)
  expect_equal(score(known_prices()[, dam := NA_real_], night), 0)
  # only the last hour is missing
  expect_equal(score(known_prices()[hour_local < 23], night), 0)
  # west has a gap in an hour it did not trade and north is complete
  expect_equal(score(known_prices()[zone == "WEST" & hour_local == 9, rt := NA], night), 1)
  expect_equal(scores_of(path)$row, "2")
  log <- read_ledger(path)
  expect_equal(score_summary(log, scores_of(path)), "1 rows scored, 5 pending")
  # the price shows up later
  expect_equal(score(known_prices(), night), 1)
  expect_equal(scores_of(path)$row, c("2", "1"))
})

test_that("a scored row keeps its first score", {
  path <- scored_ledger()
  night <- ny_time("2027-01-01 01:15:00")
  append_scores(known_prices(), path, 0.3833, night)
  before <- readLines(ledger_scores_path(path))
  # a corrected price and another cost
  expect_equal(append_scores(known_prices()[, rt := rt - 7], path, 1, night + 3600), 0)
  expect_identical(readLines(ledger_scores_path(path)), before)
  # the next day goes under it
  append_scores(known_prices("2027-01-01"), path, 0.3833, night + 86400)
  expect_identical(head(readLines(ledger_scores_path(path)), 3), before)
  expect_equal(nrow(scores_of(path)), 4)
})

test_that("a clock change day is scored over its real hours", {
  # 25 letters with a sale in the second 1 am only
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  append_ledger(toy_positions("2026-11-01", c(paste0("..S", strrep(".", 22)), strrep(".", 25))), path, ny_time("2026-10-31 01:15:00"))
  prices <- flat_prices("2026-11-01", 1, zones = c("NORTH", "WEST"))
  prices[hour_local == 1, dam := c(100, 50)[occurrence]]
  expect_equal(append_scores(prices, path, 0.5, ny_time("2026-11-02 01:15:00")), 2)
  # 50 - 30 and not 100 - 30
  expect_equal(scores_of(path)$gross_pnl, c(20, 0))
  expect_equal(scores_of(path)$net_pnl, c(19.5, 0))
})

test_that("letters that do not fit the day are an error", {
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  append_ledger(toy_positions("2026-12-31"), path, ny_time("2026-12-30 01:15:00"))
  expect_error(append_scores(known_prices(), path, 0.3833, ny_time("2027-01-01 01:15:00")), "one letter per hour")
  expect_error(letter_positions("SXB", 1), "unknown letter")
  expect_equal(letter_positions("S.B", 0.5), c(0.5, 0, -0.5))
})

test_that("ledger scores equal the profit the backtest gives that day", {
  cfg <- read_config(repo_path("config-extract.yml"))
  day <- as.Date("2024-03-29")
  prices <- sample_prices()
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  live <- live_positions(prices, sample_forecasts(), cfg, day, repo_path("sql"))
  append_ledger(live, path, ny_time("2024-03-28 01:15:00"))
  cost <- cfg$execution$cost_per_mwh
  expect_equal(append_scores(prices, path, cost, ny_time("2024-03-30 01:15:00")), 16)
  got <- read_ledger(path)[scores_of(path), on = "row"]
  # the second way goes through the thresholds and the daily table of the study
  w <- cfg$walkforward
  folds <- make_folds(min(prices$delivery_date), max(prices$delivery_date), w$train_days, w$test_days, w$embargo_days)
  spec <- declared_signals(cfg$signals)$lagged_dart
  table <- build_signal(spec, signal_input(spec, prices, NULL), 5, repo_path(spec$sql))
  run <- backtest_signal(fit_signal(spec, table, folds)$table, folds, w$thresholds, cfg$execution$position_mw, cost)
  want <- run$positions[delivery_date == day]
  want <- want[, daily_pnl(.SD, position_mw, cost), by = zone, .SDcols = names(want)]
  both <- merge(got[strategy == "lagged_dart"], want, by = "zone")
  expect_equal(both$net_pnl, both$pnl)
  expect_equal(both$mwh.x, both$mwh.y)
  # an empty comparison would also pass
  expect_gt(sum(both$mwh.x), 0)
})

test_that("nothing due means no download and only waiting days are asked for", {
  cfg <- read_config(repo_path("config.yml"))
  path <- scored_ledger()
  no_fetch <- function(...) stop("downloaded something")
  at <- function(text) function() ny_time(text)
  expect_equal(run_scoring(cfg, file.path(tempdir(), "none.csv"), at("2027-01-01 01:15:00"), no_fetch), 0)
  expect_equal(run_scoring(cfg, path, at("2026-12-31 12:00:00"), no_fetch), 0)
  asked <- NULL
  fetch <- function(cfg, days, now) {
    asked <<- days
    known_prices(days = 3)[delivery_date %in% days]
  }
  expect_equal(run_scoring(cfg, path, at("2027-01-02 01:15:00"), fetch), 4)
  expect_equal(asked, as.Date(c("2026-12-31", "2027-01-01")))
  expect_equal(run_scoring(cfg, path, at("2027-01-02 02:15:00"), no_fetch), 0)
  # 24.2334 a day at the cost in the config
  expect_equal(sum(scores_of(path)$net_pnl), 2 * 24.2334)
})

test_that("only months with waiting rows are fetched and always again", {
  cfg <- read_config(repo_path("config.yml"))
  asked <- list()
  download <- function(feed, months, live_dir, refresh) {
    asked[[feed]] <<- months
    expect_true(refresh)
    character()
  }
  days <- as.Date(c("2026-07-05", "2026-12-30", "2026-12-31"))
  fetch_scoring_prices(cfg, days, ny_time("2027-01-01 01:15:00"), download = download)
  # nothing between july and december
  expect_equal(asked, list(dam = as.Date(c("2026-07-01", "2026-12-01")), rt = as.Date(c("2026-07-01", "2026-12-01"))))
  expect_error(fetch_scoring_prices(cfg, as.Date("2025-12-31"), ny_time("2026-01-01 01:15:00"), download = download), "may not load months before")
})

test_that("a changed score is caught", {
  path <- scored_ledger()
  append_scores(known_prices(), path, 0.3833, ny_time("2027-01-01 01:15:00"))
  log <- read_ledger(path)
  file <- ledger_scores_path(path)
  clean <- read_scores(log, file)
  problem <- function(rows) {
    fwrite(rows, file)
    score_problems(log, file)
  }
  expect_equal(problem(clean), character())
  expect_match(problem(copy(clean)[1, net_pnl := 90]), "score 1 does not add up")
  expect_match(problem(copy(clean)[2, `:=`(mwh = 1, net_pnl = -0.3833)]), "score 2 has other mwh")
  expect_match(problem(copy(clean)[2, row_hash := "abc"]), "score 2 does not belong")
  expect_match(problem(rbind(clean, clean[1])), "score 3 is for a row that already has one")
  expect_match(problem(copy(clean)[1, scored_at := "2027-01-01T04:59:59Z"]), "before its delivery day was over")
  expect_error(read_scores(log, file), "score check failed")
  # scores without any ledger
  expect_match(score_problems(log[0], file), "does not belong")
})
