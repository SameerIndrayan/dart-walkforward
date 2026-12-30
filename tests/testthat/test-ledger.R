ny_time <- function(text) as.POSIXct(text, tz = market_tz)

# two made up zones with three hours each
toy_positions <- function(day) {
  data.table(
    delivery_date = as.Date(day), strategy = "toy", zone = c("WEST", "NORTH"), position_mw = "1",
    positions = c("S.B", "..."), threshold = "2", cutoff = "none", settings_hash = "abc"
  )
}

# three days in a row written at 1:15 each night
local_ledger <- function(env = parent.frame()) {
  path <- file.path(withr::local_tempdir(.local_envir = env), "ledger.csv")
  for (day in c("2026-12-31", "2027-01-01", "2027-01-02")) {
    append_ledger(toy_positions(day), path, ny_time(paste(as.Date(day) - 1L, "01:15:00")))
  }
  path
}

# what someone who knows the format would do after a change
rehash <- function(rows) {
  previous <- ledger_genesis
  for (i in seq_len(nrow(rows))) {
    set(rows, i, "row", as.character(i))
    set(rows, i, "prev_hash", previous)
    previous <- hash_ledger_rows(rows[i])
    set(rows, i, "row_hash", previous)
  }
  rows
}

save_ledger <- function(rows, path, tip = TRUE) {
  fwrite(rows, path)
  if (tip) fwrite(data.table(rows = nrow(rows), row_hash = rows$row_hash[nrow(rows)]), ledger_tip_path(path))
}

test_that("the hashes match ones worked out in python", {
  path <- file.path(withr::local_tempdir(), "ledger.csv")
  expect_equal(append_ledger(toy_positions("2026-12-31"), path, ny_time("2026-12-30 01:15:00")), 2)
  log <- read_ledger(path)
  expect_equal(log$written_at, rep("2026-12-30T06:15:00Z", 2))
  # hashlib.sha256 of the cells joined by new lines with 64 zeros as the first prev_hash
  first <- "bf6f491cf1db01b84d7ed761b520d2426ccf1cba8a40919b83d7c726688352c5"
  second <- "4b5f7ae4d79a8e9c754388a0c5f287baf0af975f37504eccd50a2f5328224342"
  expect_equal(log$row_hash, c(first, second))
  expect_equal(log$prev_hash, c(strrep("0", 64), first))
})

test_that("an untouched ledger passes and old lines stay byte for byte", {
  path <- local_ledger()
  expect_equal(ledger_problems(path), character())
  before <- readLines(path)
  expect_length(before, 1 + 3 * 2)
  append_ledger(toy_positions("2027-01-04"), path, ny_time("2027-01-03 04:59:59"))
  expect_identical(head(readLines(path), 7), before)
  # 3 january was never written and that is said out loud
  expect_equal(ledger_summary(read_ledger(path)), "8 rows for 4 days from 2026-12-31 to 2027-01-04, 1 days missing")
})

test_that("an edited row is caught in every column", {
  path <- local_ledger()
  clean <- read_ledger_text(path)
  for (name in setdiff(ledger_columns(), "row_hash")) {
    rows <- copy(clean)
    set(rows, 3L, name, "7")
    save_ledger(rows, path)
    expect_match(ledger_problems(path)[1], "line 3 was edited", info = name)
  }
  # a new hash on the edited row no longer fits the row after it
  rows <- copy(clean)[3, positions := "SSS"]
  rows[3, row_hash := hash_ledger_rows(rows[3])]
  save_ledger(rows, path)
  expect_match(ledger_problems(path), "line 4 does not follow", all = FALSE)
})

test_that("a removed row is caught at the start in the middle and at the end", {
  path <- local_ledger()
  clean <- read_ledger_text(path)
  save_ledger(clean[-1], path)
  expect_match(ledger_problems(path), "line 1 does not follow", all = FALSE)
  save_ledger(clean[-3], path)
  expect_match(ledger_problems(path), "line 3 does not follow", all = FALSE)
  # the rows left are still a good chain so only the tip file knows
  fwrite(data.table(rows = 6, row_hash = clean$row_hash[6]), ledger_tip_path(path))
  save_ledger(clean[1:4], path, tip = FALSE)
  expect_equal(ledger_problems(path), "the last line is not the one in the tip file")
  # deleting the tip as well does not hide it
  file.remove(ledger_tip_path(path))
  expect_equal(ledger_problems(path), "the tip file is gone")
})

test_that("rows that swapped places are caught", {
  path <- local_ledger()
  save_ledger(read_ledger_text(path)[c(1, 3, 2, 4:6)], path)
  expect_match(ledger_problems(path), "line 2 does not follow", all = FALSE)
})

test_that("a back-dated row is caught even when every hash was redone", {
  path <- local_ledger()
  clean <- read_ledger_text(path)
  # a day slipped in after the fact with a time that looks right on its own
  late <- copy(clean)[5:6, `:=`(delivery_date = "2026-12-30", written_at = "2026-12-29T06:15:00Z")]
  save_ledger(rehash(late), path)
  expect_match(ledger_problems(path), "line 5 is back-dated", all = FALSE)
  # an older stamp on a row for the same day
  early <- copy(clean)[5:6, written_at := "2026-12-31T06:15:00Z"]
  save_ledger(rehash(early), path)
  expect_match(ledger_problems(path), "line 5 was not written in time", all = FALSE)
  # a delivery day whose prices were already out
  old <- copy(clean)[5:6, delivery_date := "2026-12-20"]
  save_ledger(rehash(old), path)
  expect_match(ledger_problems(path), "line 5 was not written in time", all = FALSE)
  # 5 am is 10:00 utc in winter and one second earlier is still fine
  at <- function(time) {
    save_ledger(rehash(copy(clean)[5:6, written_at := time]), path)
    ledger_problems(path)
  }
  expect_equal(at("2027-01-01T09:59:59Z"), character())
  expect_match(at("2027-01-01T10:00:00Z"), "line 5 was not written in time")
})

test_that("writing the same day twice adds nothing even with other positions", {
  path <- local_ledger()
  before <- lapply(c(path, ledger_tip_path(path)), readLines)
  changed <- toy_positions("2027-01-02")[, positions := "BBB"]
  expect_equal(append_ledger(changed, path, ny_time("2027-01-01 03:00:00")), 0)
  expect_identical(lapply(c(path, ledger_tip_path(path)), readLines), before)
  # a copy pasted in by hand with good hashes is caught too
  rows <- read_ledger_text(path)
  save_ledger(rehash(rbind(rows, rows[6])), path)
  expect_match(ledger_problems(path), "line 7 repeats a position")
})

test_that("only tomorrow can be written and only before bids close", {
  path <- local_ledger()
  before <- readLines(path)
  add <- function(day, now) append_ledger(toy_positions(day), path, ny_time(now))
  expect_error(add("2027-01-03", "2027-01-02 05:00:00"), "closed")
  expect_error(add("2027-01-05", "2027-01-02 01:00:00"), "only tomorrow")
  expect_error(add("2026-12-30", "2027-01-02 01:00:00"), "only tomorrow")
  # a computer clock that was turned back
  expect_error(add("2026-12-30", "2026-12-29 01:00:00"), "clock is behind")
  expect_identical(readLines(path), before)
  # late evening in california is already the next day in new york
  expect_equal(tomorrow_in_market(as.POSIXct("2027-01-01 21:30:00", tz = "America/Los_Angeles")), as.Date("2027-01-03"))
})

test_that("a broken ledger is never added to", {
  path <- local_ledger()
  save_ledger(read_ledger_text(path)[-3], path)
  before <- readLines(path)
  expect_error(append_ledger(toy_positions("2027-01-03"), path, ny_time("2027-01-02 01:15:00")), "ledger check failed")
  expect_identical(readLines(path), before)
  file.remove(path)
  # losing the file must not start a fresh one
  expect_error(append_ledger(toy_positions("2027-01-03"), path, ny_time("2027-01-02 01:15:00")), "ledger is gone")
  expect_false(file.exists(path))
})
