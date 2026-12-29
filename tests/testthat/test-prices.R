head_line <- "Time Stamp,Name,PTID,LBMP ($/MWHr),Marginal Cost Losses ($/MWHr),Marginal Cost Congestion ($/MWHr)"

test_that("quoted real time rows parse and interface rows are dropped", {
  lines <- c(
    gsub("([^,]+)", '"\\1"', head_line),
    '"03/01/2024 00:00","WEST",61752,25.93,-1.59,0.00',
    '"03/01/2024 00:00","PJM",61847,28.00,-0.27,-3.65'
  )
  out <- parse_lbmp(lines, "WEST")
  expect_equal(nrow(out), 1)
  expect_equal(out$price, 25.93)
  expect_equal(out$delivery_date, as.Date("2024-03-01"))
})

test_that("repeated november hour gets numbered in file order", {
  lines <- c(head_line, "11/03/2024 01:00,CAPITL,61757,28.66,1.21,0.00", "11/03/2024 01:00,CAPITL,61757,28.56,1.23,0.00")
  out <- parse_lbmp(lines, "CAPITL")
  expect_equal(out$occurrence, 1:2)
  expect_equal(out$price, c(28.66, 28.56))
})

test_that("a changed header stops the parser", {
  expect_error(parse_lbmp(c("Time Stamp,Name,Price", "03/01/2024 00:00,WEST,1"), "WEST"), "header changed")
})

test_that("an hour found in one feed only is kept as missing", {
  dam <- data.table(delivery_date = as.Date("2024-03-01"), hour_local = 0:1, occurrence = 1L, zone = "WEST", price = c(1, 2))
  both <- combine_prices(dam, dam[1])
  expect_equal(both$dam, c(1, 2))
  expect_equal(both$rt, c(1, NA))
})

test_that("committed extract covers both clock change days", {
  march <- read_extract(repo_path("data", "extract", "prices_2024-03-01_2024-03-31.csv"))
  november <- read_extract(repo_path("data", "extract", "prices_2024-11-01_2024-11-04.csv"))
  # 31 days times 24 minus the skipped hour times 2 zones
  expect_equal(nrow(march), (31 * 24 - 1) * 2)
  expect_equal(nrow(november), (4 * 24 + 1) * 2)
  zones <- c("N.Y.C.", "WEST")
  expect_true(all(check_prices(march, zones)$failures == 0))
  expect_true(all(check_prices(november, zones)$failures == 0))
})
