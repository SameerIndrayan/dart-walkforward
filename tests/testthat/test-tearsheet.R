# two windows of three training days one skipped day and two test days
small_folds <- function() make_folds("2024-06-01", "2024-06-08", train_days = 3, test_days = 2, embargo_days = 1)

# the four test days run from june 5 to june 8
small_daily <- function() {
  days <- as.Date("2024-06-05") + 0:3
  book <- function(name, pnl) data.table(strategy = name, delivery_date = days, pnl = pnl, mwh = 2)
  rbind(
    book("lagged_dart", c(5, -3, -4, 6)), book("lagged_dart_filtered", c(1, 1, -1, 1)),
    book("always_sell", c(-1, 2, -3, 1)), book("random", c(1, -1, 1, -2))
  )
}

small_trials <- function() {
  log <- data.table(
    logged_on = "2024-07-01", config_hash = c("aaaaaaaaaaaa", "bbbbbbbbbbbb", "cccccccccccc", "dddddddddddd"),
    signal = "lagged_dart", threshold = c("1", "Inf", "picked", "5"), cutoff = "none", settings = "x=1",
    train_start = "2024-06-01", test_start = "2024-06-05", test_end = "2024-06-08", folds = 2,
    train_sharpe = c(2, 0, NA, 1), test_days = 4, test_mwh = c(8, 0, 8, 8), test_net_pnl = c(4, 0, -8, 1),
    test_net_per_mwh = c(0.5, NA, -1, 0.125), test_sharpe = c(3, 0, -2, 1)
  )
  pnl <- list(c(5, -3, -4, 6), c(0, 0, 0, 0), c(-1, -2, -3, -2))
  # the last setup is only in the log
  days <- rbindlist(Map(function(hash, p) {
    data.table(strategy = hash, delivery_date = as.Date("2024-06-05") + 0:3, pnl = p, mwh = 2)
  }, log$config_hash[1:3], pnl))
  list(log = log, days = days)
}

no_ledger <- function() read_scored_ledger("no such ledger.csv")

# two nights with two zones each and only the first day scored
small_ledger <- function(env = parent.frame()) {
  path <- file.path(withr::local_tempdir(.local_envir = env), "ledger.csv")
  add <- function(day, now) {
    # ridge is written first to see that the page puts it second
    both <- rbind(toy_positions(day, strrep(c("S", "."), 24), "ridge"), toy_positions(day, strrep(c("B", "."), 24), "lagged_dart"))
    append_ledger(both, path, ny_time(now))
  }
  add("2026-12-31", "2026-12-30 01:15:00")
  add("2027-01-02", "2027-01-01 02:15:00")
  prices <- flat_prices("2026-12-31", 1, zones = c("NORTH", "WEST"), dam = 31, rt = 30)
  append_scores(prices, path, 0.5, ny_time("2027-01-01 02:15:00"))
  read_scored_ledger(path)
}

small_parts <- function(is_sample = TRUE, daily = small_daily(), ledger = no_ledger()) {
  tried <- small_trials()
  zeros <- break_even(daily, 0.5, 0.1)
  extra <- list(
    summarise_strategies(daily), bootstrap_intervals(daily, list(block_days = 2, resamples = 20, level = 0.9, seed = 1)),
    deflate_strategies(daily, tried$log), zeros
  )
  exposure <- CJ(strategy = "lagged_dart", zone = c("WEST", "N.Y.C."), hour_local = 0:23)[, net_pnl := 1]
  tearsheet_parts(
    daily, small_folds(), exposure, sweep_costs(daily, 0.5, list(max_per_mwh = 2, step_per_mwh = 0.5)), zeros,
    Reduce(add_columns, extra), tried$days, tried$log, 0.5, "2025-01-01", is_sample, ledger
  )
}

test_that("drawdown follows a series worked by hand", {
  # totals are 5 2 -2 4 and the highest so far is always 5
  expect_equal(drawdown(c(5, -3, -4, 6)), c(0, 3, 7, 1))
  # the start counts as a high point
  expect_equal(drawdown(c(-2, 1)), c(2, 1))
  expect_equal(max_drawdown(c(5, -3, -4, 6)), 7)
})

test_that("the drawdown figure has the hand worked values below zero", {
  curve <- as.data.table(draw_drawdown(small_daily(), small_folds())$data)
  expect_equal(curve[panel == "No filter", fall], c(0, -3, -7, -1))
  # baselines stay out
  expect_equal(unique(as.character(curve$strategy)), "Lagged DART signal")
})

test_that("the periods are the ones in the folds", {
  out <- period_table(small_folds(), as.Date("2025-01-01"))
  expect_equal(out$From, c("1 June 2024", "4 June 2024", "5 June 2024", "1 January 2025"))
  expect_equal(out$To, c("3 June 2024", "4 June 2024", "8 June 2024", "not loaded"))
  expect_equal(out$Days, c("3", "1", "4 in 2 windows", "not opened"))
})

small_holdout <- function() {
  s <- summarise_strategies(small_daily())[, `:=`(sharpe_low = c(-1, NA, -1, -1), sharpe_high = c(2, NA, 1, 1))]
  record <- data.table(unlocked_at = "2026-02-03T10:00:00Z", tag = "freeze", first_day = "2025-01-01", last_day = "2025-12-31")
  list(record = record, summary = s)
}

test_that("an opened holdout shows its dates and the verdict on the named signal", {
  held <- small_holdout()
  out <- period_table(small_folds(), as.Date("2025-01-01"), held$record)
  expect_equal(c(out$To[4], out$Days[4]), c("31 December 2025", "365, opened once"))
  panel <- holdout_panel(held, "lagged_dart")
  # 5 less 3 less 4 plus 6 is 4 dollars but the interval goes below zero
  expect_match(panel$text, "opened once, on 3 February 2026.*: Lagged DART signal. Verdict: inconclusive, with a net P&L of \\$4 ")
  expect_equal(panel$table$`Sharpe interval`[1:2], c("-1.00 to 2.00", "none"))
  expect_null(holdout_panel(NULL, "lagged_dart"))
})

test_that("the shading stops where the first test day starts", {
  for (figure in list(draw_equity(small_daily(), small_folds()), draw_drawdown(small_daily(), small_folds()))) {
    shade <- ggplot2::layer_data(figure, 1)
    expect_equal(as.Date(shade$xmin[1]), as.Date("2024-06-01"))
    expect_equal(as.Date(shade$xmax[1]), as.Date("2024-06-05"))
    expect_equal(unique(ggplot2::layer_data(figure, 3)$label), "train")
    expect_equal(unique(ggplot2::layer_data(figure, 4)$label), "test")
  }
})

test_that("each window has its own training and test bar", {
  bars <- as.data.table(draw_windows(small_folds())$data)
  # a bar ends at midnight after its last day
  expect_equal(bars[period == "train", from], as.Date(c("2024-06-01", "2024-06-03")))
  expect_equal(bars[period == "train", to], as.Date(c("2024-06-04", "2024-06-06")))
  expect_equal(bars[period == "test", from], as.Date(c("2024-06-05", "2024-06-07")))
  expect_equal(bars[period == "test", to], as.Date(c("2024-06-07", "2024-06-09")))
})

test_that("the trial table keeps every logged setup", {
  tried <- small_trials()
  out <- trial_sheet(tried$days, tried$log)
  expect_equal(out$Setup, c("Fixed threshold 1", "Never trade", "Threshold picked in training", "Fixed threshold 5"))
  expect_equal(out$`Training Sharpe`, c("2.00", "0.00", "none", "1.00"))
  expect_equal(out$`Test net P&L`, c("$4", "$0", "-$8", "$1"))
  expect_equal(out$`Test net per MWh`, c("$0.50", "none", "-$1.00", "$0.12"))
  # a flat book has no shape and the last one has no days in this run
  expect_equal(out$`Deflated Sharpe`[c(2, 4)], c("none", "none"))
  # same number as the headline would get for the same days
  own <- deflate_strategies(tried$days, tried$log)[strategy == "aaaaaaaaaaaa", deflated_sharpe]
  expect_equal(out$`Deflated Sharpe`[1], chance(own))
  expect_equal(out$`Config hash`[1], "aaaaaaaa")
})

test_that("the verdict follows the numbers", {
  s <- data.table(
    strategy = c("lagged_dart", "ridge", "random"), sharpe = c(0.5, 1.2, 3), trials = c(40, 40, NA),
    lucky_sharpe = c(1.7, 1.7, NA), deflated_sharpe = c(0.01, 0.2, NA)
  )
  # random has the highest sharpe but was never picked
  expect_match(verdict(s), "best signal is Ridge regression with a Sharpe ratio of 1.20")
  expect_match(verdict(s), "No signal reaches")
  s[2, deflated_sharpe := 0.97]
  expect_match(verdict(s), "reach the usual bar.*: Ridge regression\\.")
})

test_that("days that do not match the windows are refused", {
  late <- small_daily()[delivery_date > as.Date("2024-06-05")]
  # it stops before it looks at anything else
  expect_error(tearsheet_parts(late, small_folds()), "do not cover the test windows")
})

page_text <- function(path) paste(readLines(path, encoding = "UTF-8", warn = FALSE), collapse = "\n")

# cells of every table on the page as lists of rows
page_tables <- function(path) {
  html <- page_text(path)
  pick <- function(text, tag) regmatches(text, gregexpr(sprintf("(?s)<%s[ >].*?</%s>", tag, tag), text, perl = TRUE))[[1]]
  clean <- function(cell) {
    text <- trimws(gsub("<[^>]*>", "", cell))
    # html writes these three as names
    gsub("&amp;", "&", gsub("&gt;", ">", gsub("&lt;", "<", text)))
  }
  lapply(pick(html, "table"), function(table) {
    rows <- lapply(pick(table, "tr"), function(row) clean(pick(row, "td")))
    do.call(rbind, rows[lengths(rows) > 0])
  })
}

test_that("the page is one file with every section in it", {
  path <- file.path(withr::local_tempdir(), "new", "sheet.html")
  expect_equal(render_tearsheet(repo_path("report", "tearsheet.Rmd"), small_parts(), path), path)
  # nothing is left next to it
  expect_equal(list.files(dirname(path)), "sheet.html")
  html <- page_text(path)
  for (title in c("Training and test periods", "Equity by signal", "Drawdown", "Profit by zone and hour", "Cost curve", "Every setup tried", "Forward ledger")) {
    expect_match(html, paste0(title, "</h2>"), fixed = TRUE)
  }
  images <- regmatches(html, gregexpr("<img[^>]*>", html))[[1]]
  expect_length(images, 5)
  # pictures are inside the file and described for screen readers
  expect_true(all(grepl("src=\"data:image/png;base64,", images, fixed = TRUE)))
  expect_true(all(grepl("alt=\"[A-Z]", images)))
  expect_no_match(html, "(src|href)=\"(https?:|//|[a-z_/]+\\.)")
  expect_match(html, "small committed sample", fixed = TRUE)
  tables <- page_tables(path)
  expect_equal(vapply(tables, nrow, integer(1)), c(4L, 4L, 4L))
  expect_equal(tables[[3]], unname(as.matrix(small_parts()$trials)))
})

test_that("the ledger panel has the start date and keeps pending rows apart", {
  out <- ledger_panel(small_ledger())
  expect_match(out$start, "starts with delivery on 31 December 2026.*written on 30 December 2026 at 01:15 New York time")
  # 1 january was never written
  expect_equal(unlist(out$status, use.names = FALSE), c("31 December 2026", "2 January 2027", "2", "1", "4", "4"))
  expect_equal(out$results$Strategy, c("Lagged DART signal", "Ridge regression"))
  expect_equal(out$results$`Rows pending`, c("2", "2"))
  # 24 hours at one dollar either way less 24 times 0.50
  expect_equal(out$results$`Net P&L`, c("-$36", "$12"))
  expect_equal(out$results$`Net per MWh`, c("-$1.50", "$0.50"))
})

test_that("a ledger without scores shows none and not zero", {
  ledger <- small_ledger()
  ledger$scores <- empty_scores()
  out <- ledger_panel(ledger)
  expect_equal(out$status$`Rows pending`, "8")
  expect_equal(out$results$`Net P&L`, c("none", "none"))
  expect_equal(out$results$`Net per MWh`, c("none", "none"))
})

test_that("the page shows the ledger start date or says there is none", {
  path <- file.path(withr::local_tempdir(), "sheet.html")
  ledger <- small_ledger()
  render_tearsheet(repo_path("report", "tearsheet.Rmd"), small_parts(ledger = ledger), path)
  # line breaks in the html can fall anywhere
  text <- gsub("\\s+", " ", page_text(path))
  expect_match(text, "The ledger starts with delivery on 31 December 2026.", fixed = TRUE)
  tables <- page_tables(path)
  expect_length(tables, 5)
  expect_equal(tables[[4]], unname(as.matrix(ledger_panel(ledger)$status)))
  expect_equal(tables[[5]], unname(as.matrix(ledger_panel(ledger)$results)))
  render_tearsheet(repo_path("report", "tearsheet.Rmd"), small_parts(), path)
  expect_match(gsub("\\s+", " ", page_text(path)), "The ledger has no rows yet, so it has no start date.", fixed = TRUE)
})

test_that("only the sample has the sample warning", {
  path <- file.path(withr::local_tempdir(), "sheet.html")
  render_tearsheet(repo_path("report", "tearsheet.Rmd"), small_parts(is_sample = FALSE), path)
  expect_no_match(page_text(path), "small committed sample", fixed = TRUE)
})

test_that("the committed page has the committed results", {
  results <- read_results(repo_path("results"), repo_path("data", "trial_log.csv"))
  tables <- page_tables(repo_path("docs", "tearsheet.html"))
  expect_equal(tables[[1]], unname(as.matrix(headline_sheet(results$summary))))
  rows <- unique(results$log, by = "config_hash", fromLast = TRUE)
  held <- read_holdout(repo_path("data", "holdout_unlock.csv"), repo_path("results"))
  expect_equal(tables[[4]], unname(as.matrix(holdout_table(held$summary))))
  # every try in the log is on the page
  expect_equal(tables[[3]][, 9], substr(rows$config_hash, 1, 8))
  expect_equal(tables[[3]][, 6], money(rows$test_net_pnl))
  expect_no_match(page_text(repo_path("docs", "tearsheet.html")), "small committed sample", fixed = TRUE)
})
