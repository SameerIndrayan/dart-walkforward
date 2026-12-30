example_lines <- function() readLines(repo_path("docs", "WORKED_EXAMPLE.md"), encoding = "UTF-8")

# the script reads files from the repo root like every other script
run_example <- function() {
  withr::with_dir(repo_path(), capture.output(source(file.path("scripts", "worked_example.R"), local = new.env())))
}

# each table under its hidden name
named_tables <- function(lines) {
  starts <- grep("^<!-- table: ", lines)
  names(starts) <- sub("^<!-- table: (.*) -->$", "\\1", lines[starts])
  lapply(starts, function(at) {
    rest <- lines[-seq_len(at)]
    rest[cumsum(!startsWith(rest, "|")) == 0]
  })
}

# lines inside a plain fence that say something equals something
example_sums <- function(lines) {
  fences <- startsWith(lines, "```")
  inside <- cumsum(fences) %% 2 == 1 & !fences
  grep(" = ", lines[inside], value = TRUE, fixed = TRUE)
}

# works a sum out and rounds it like the page did
sum_is_right <- function(line) {
  parts <- strsplit(line, " = ", fixed = TRUE)[[1]]
  # only arithmetic gets evaluated
  if (length(parts) != 2 || !grepl("^[-0-9.+*/^() ]+$", gsub("sqrt", "", parts[1]))) stop("not a sum: ", line)
  decimals <- nchar(sub("^[^.]*[.]?", "", parts[2]))
  value <- eval(parse(text = parts[1]), baseenv())
  isTRUE(all.equal(round(value, decimals), as.numeric(parts[2]), tolerance = 1e-9))
}

decimals_in <- function(text) unlist(regmatches(text, gregexpr("[0-9]+[.][0-9]+", text)))

test_that("a wrong sum is found", {
  expect_true(sum_is_right("(1 + 2.5) / 2 = 1.75"))
  expect_true(sum_is_right("-1 - 2 = -3"))
  expect_false(sum_is_right("1 - 2 = 1"))
  expect_false(sum_is_right("1.234 + 1 = 2.24"))
  expect_error(sum_is_right("quit() = 1"), "not a sum")
})

test_that("the tables on the page are what the script prints", {
  printed <- named_tables(run_example())
  expect_named(printed, c("signals", "training", "test", "result"))
  expect_equal(named_tables(example_lines()), printed)
})

test_that("every sum on the page is right and uses numbers the reader has", {
  sums <- example_sums(example_lines())
  expect_gt(length(sums), 10)
  for (line in sums) expect_true(sum_is_right(line), label = line)
  # the two parts of the cost are given in the config
  execution <- read_config(repo_path("config-extract.yml"))$execution
  known <- c(decimals_in(unlist(named_tables(example_lines()))), execution$fee_per_mwh, execution$slippage_per_mwh)
  for (line in sums) {
    parts <- strsplit(line, " = ", fixed = TRUE)[[1]]
    expect_equal(setdiff(decimals_in(parts[1]), known), character(0), label = line)
    # a later sum can start from this answer
    known <- c(known, decimals_in(parts[2]))
  }
})

test_that("the code gives the answers worked out by hand", {
  # gaps of 8 to 14 march typed from the page and not read from the file
  days <- as.Date("2024-03-08") + 0:6
  gaps <- c(7.98, 2.27, 3.96, -39.18, -137.51, 0.61, 7.07)
  prices <- data.table(delivery_date = days, hour_local = 8L, occurrence = 1L, zone = "WEST", dam = gaps, rt = 0)
  signal <- signals_for(prices, lookback = 3, min_days = 3)$signal
  # 14.21 and -32.95 and -172.73 over three
  expect_equal(signal[5:7], c(14.21, -32.95, -172.73) / 3, tolerance = 1e-6)
  position <- signal_to_position(signal[5:7], 2)
  expect_equal(position, c(1, -1, -1))
  net <- hourly_pnl(position, gaps[5:7], 0, 0.3833)
  expect_equal(net, c(-137.8933, -0.9933, -7.4533))
  expect_equal(max_drawdown(net), 146.3399)
  # the spike share quoted in the text
  expect_equal(percent(net[1] / sum(net)), "94%")
  # training profits of the 1 and 2 dollar columns
  expect_equal(round(annualised_sharpe(c(0, -11.4633, 6.4267, 7.5967, 1.8867)), 2), 2.24)
})

test_that("the settings on the page are the ones in the full study", {
  cfg <- read_config(repo_path("config.yml"))
  walk <- cfg$walkforward
  rows <- c(
    sprintf("| Days in the signal average | 3 | %d |", cfg$signals$lagged_dart$lookback_days),
    sprintf("| Training days | 5 | %d |", walk$train_days),
    sprintf("| Days skipped | 2 | %d |", walk$embargo_days),
    sprintf("| Test days | 3 | %d |", walk$test_days),
    sprintf("| Zones and hours | 1 zone, 1 hour | %d zones, all hours |", length(cfg$data$zones))
  )
  expect_equal(setdiff(rows, example_lines()), character(0))
})

test_that("the readme links to the worked example", {
  readme <- readLines(repo_path("README.md"), encoding = "UTF-8")
  expect_match(readme, "](docs/WORKED_EXAMPLE.md)", fixed = TRUE, all = FALSE)
})
