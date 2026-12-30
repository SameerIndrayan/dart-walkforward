live_cfg <- function() read_config(repo_path("config.yml"))

test_that("the window for tomorrow is the one the study would use", {
  # windows start on 2 july 2021 plus 30 days each and number 67 starts 66 * 30 = 1980 days later
  live <- live_window(live_cfg(), as.Date("2026-12-31"))
  expect_equal(live$fold$test_start, as.Date("2021-07-02") + 1980)
  expect_equal(live$fold$test_start, as.Date("2026-12-03"))
  # two days skipped then 180 to train on
  expect_equal(live$fold$train_end, as.Date("2026-11-30"))
  expect_equal(live$fold$train_start, as.Date("2026-06-04"))
  # 28 days back for a day means starting at d minus 29
  expect_equal(live$history_start, as.Date("2026-05-06"))
})

test_that("only live months can be asked for", {
  now <- as.POSIXct("2026-12-30 01:15:00", tz = market_tz)
  expect_equal(live_months("2026-10-20", "2026-12-29", "2026-01-01", now), as.Date(c("2026-10-01", "2026-11-01", "2026-12-01")))
  expect_error(live_months("2025-12-31", "2026-02-01", "2026-01-01", now), "may not load months before")
  expect_error(live_months("2026-12-01", "2027-01-01", "2026-01-01", now), "has not started")
})

test_that("a window that reaches into the holdout stops before any download", {
  no_download <- function(...) stop("downloaded something")
  # 1 march 2026 needs prices from 2025
  now <- as.POSIXct("2026-02-28 01:15:00", tz = market_tz)
  expect_error(fetch_live(live_cfg(), as.Date("2026-03-01"), now, download = no_download), "may not load months before 2026-01-01")
})

test_that("a ledger start inside the holdout year is refused", {
  text <- readLines(repo_path("config.yml"))
  f <- withr::local_tempfile(lines = sub("first_month: 2026-01-01", "first_month: 2025-12-01", text), fileext = ".yml")
  expect_error(read_config(f), "ledger reaches into the holdout")
})

test_that("a month is fetched again until it was saved after its end", {
  path <- withr::local_tempfile(fileext = ".zip")
  writeBin(charToRaw("PK made up"), path)
  saved <- function(text) {
    Sys.setFileTime(path, as.POSIXct(text, tz = market_tz))
    month_is_settled(path, "2026-11-01")
  }
  expect_false(saved("2026-11-20 01:00:00"))
  expect_false(saved("2026-12-02 23:00:00"))
  expect_true(saved("2026-12-03 00:00:00"))
  expect_false(month_is_settled("no such file", "2026-11-01"))
})

test_that("only gaps named in the config are let through", {
  prices <- flat_prices("2026-07-01", 5)
  prices[delivery_date %in% as.Date(c("2026-07-02", "2026-07-04")), rt := NA]
  days <- as.Date("2026-07-01") + 0:4
  gaps <- gap_days(list(c("2026-07-02", "2026-07-02"), c("2026-07-04", "2026-07-04")))
  out <- check_live_prices(prices, "WEST", gaps, days)
  # still missing after the check and never a made up number
  expect_equal(sum(is.na(out$rt)), 48)
  expect_equal(out[!is.na(rt), unique(rt)], 30)
  expect_error(check_live_prices(prices, "WEST", gaps[1], days), "missing_prices 24")
  expect_error(check_live_prices(prices, "WEST", gap_days(NULL), days), "missing_prices 48")
  # a day ahead price missing on a gap day is still an error
  expect_error(check_live_prices(copy(prices)[1:24 + 24, dam := NA], "WEST", gaps, days), "missing_prices 24")
})

test_that("the july 2026 gap has 19 days", {
  days <- gap_days(live_cfg()$ledger$no_realtime)
  expect_length(days, 19)
  # the 19th was posted
  expect_false(as.Date("2026-07-19") %in% days)
})

# made up monthly zips for march 2026 the way the server has them on the morning of the 27th
local_live_zips <- function(rt_hours_today, env = parent.frame()) {
  # the zip clock follows the session so pin it to new york
  withr::local_timezone(market_tz)
  dir <- withr::local_tempdir(.local_envir = env)
  prices <- flat_prices("2026-03-01", 27)
  # the 27th is still running in real time
  posted <- prices[delivery_date < as.Date("2026-03-27") | hour_local < rt_hours_today]
  for (feed in c("dam", "rt")) {
    rows <- if (feed == "dam") prices else posted
    stamp <- sprintf("%s %02d:00", format(rows$delivery_date, "%m/%d/%Y"), rows$hour_local)
    csv <- file.path(dir, paste0(feed, ".csv"))
    writeLines(c(paste(lbmp_header, collapse = ","), sprintf("%s,WEST,61752,%.2f,0.00,0.00", stamp, rows[[feed]])), csv)
    utils::zip(file.path(dir, paste0(feed, ".zip")), csv, flags = "-jq")
  }
  versions <- forecast_table("2026-03-01", 27)
  files <- vapply(split(versions, by = "first_day"), function(v) {
    f <- file.path(dir, format(v$first_day[1], "%Y%m%disolf.csv"))
    stamp <- sprintf("%s %02d:00", format(v$delivery_date, "%m/%d/%Y"), v$hour_local)
    writeLines(c(paste(forecast_header, collapse = ","), paste0(stamp, ",1,1,1,1,1,1,1,1,1,1,1000,1")), f)
    Sys.setFileTime(f, v$saved_at[1])
    f
  }, "")
  utils::zip(file.path(dir, "forecast.zip"), files, flags = "-jqX")
  dir
}

test_that("a fetch keeps full days only and asks for no more months than it needs", {
  dir <- local_live_zips(rt_hours_today = 5)
  cfg <- read_config(repo_path("config-extract.yml"))
  cfg$data$first_month <- "2026-03-01"
  cfg$data$zones <- "WEST"
  cfg$ledger$first_month <- "2026-01-01"
  asked <- character()
  download <- function(feed, months, live_dir) {
    asked <<- c(asked, paste(feed, months))
    file.path(dir, paste0(feed, ".zip"))
  }
  now <- as.POSIXct("2026-03-27 01:15:00", tz = market_tz)
  live <- fetch_live(cfg, as.Date("2026-03-28"), now, download = download)
  expect_setequal(asked, c("dam 2026-03-01", "rt 2026-03-01", "forecast 2026-03-01"))
  # tests start on 17 22 and 27 march so training is 11 to 24 march and 8 days come before that
  expect_equal(range(live$prices$delivery_date), as.Date(c("2026-03-03", "2026-03-26")))
  expect_equal(max(live$forecasts$first_day), as.Date("2026-03-27"))
  # one night later the 27th still has five hours so nothing can be written
  later <- as.POSIXct("2026-03-28 01:15:00", tz = market_tz)
  expect_error(fetch_live(cfg, as.Date("2026-03-29"), later, download = download), "missing_prices 19")
  # two nights later the 28th is in neither file
  latest <- as.POSIXct("2026-03-29 01:15:00", tz = market_tz)
  expect_error(fetch_live(cfg, as.Date("2026-03-30"), latest, download = download), "missing_zone_hours 24")
})
