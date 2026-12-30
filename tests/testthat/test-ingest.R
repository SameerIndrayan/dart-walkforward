test_that("feed urls match the names nyiso uses", {
  expect_equal(
    feed_url("dam", "2024-01-01"),
    "https://mis.nyiso.com/public/csv/damlbmp/20240101damlbmp_zone_csv.zip"
  )
  expect_equal(
    feed_url("forecast", "2024-11-01"),
    "https://mis.nyiso.com/public/csv/isolf/20241101isolf_csv.zip"
  )
  expect_error(feed_url("gas", "2024-01-01"), "unknown feed")
})

test_that("month sequence includes both ends and crosses a year", {
  expect_equal(
    month_sequence("2023-11-01", "2024-02-01"),
    as.Date(c("2023-11-01", "2023-12-01", "2024-01-01", "2024-02-01"))
  )
})

test_that("month days run from the first of one month to the end of the other", {
  # 29 days in february 2024 and 31 in march
  days <- month_days("2024-02-01", "2024-03-01")
  expect_length(days, 60)
  expect_equal(range(days), as.Date(c("2024-02-01", "2024-03-31")))
  # a day inside a month means the whole month like the file names do
  expect_equal(month_days("2023-12-31", "2023-12-31"), as.Date("2023-12-01") + 0:30)
})

test_that("an html error page is not accepted as a zip", {
  page <- withr::local_tempfile(lines = "<html>not found</html>")
  expect_false(is_valid_zip(page))
  expect_false(is_valid_zip("no such file"))
})

test_that("checksum matches the published sha256 of abc", {
  f <- withr::local_tempfile()
  writeBin(charToRaw("abc"), f)
  row <- file_checksums(f)
  expect_equal(row$bytes, 3)
  expect_equal(row$sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
})
