# share of splits where the winner ends up at or below the median
pbo_of <- function(pnl, blocks) mean(cscv_splits(pnl, blocks)$below_median)

noise_pnl <- function(days, setups) {
  matrix(rnorm(days * setups), days, dimnames = list(NULL, paste0("s", seq_len(setups))))
}

# one day per block
four_blocks <- function() cbind(steady = c(3, 1, 2, 4), early = c(5, 4, -1, -2), late = c(-3, -1, 5, 6))

test_that("four blocks match a count done by hand", {
  splits <- cscv_splits(four_blocks(), 4)
  # six ways to take two blocks out of four
  expect_equal(splits$in_blocks, c("1|2", "1|3", "1|4", "2|3", "2|4", "3|4"))
  # two days with profits a and b have mean (a+b)/2 and sd |a-b|/sqrt(2) so only (a+b)/|a-b| matters
  hand <- rbind(
    # 3 and 1 then 3 and 2 then 3 and 4 then 1 and 2 then 1 and 4 then 2 and 4
    steady = c(4 / 2, 5 / 1, 7 / 1, 3 / 1, 5 / 3, 6 / 2),
    # wins the first column and is last in the sixth
    early = c(9 / 1, 4 / 6, 3 / 7, 3 / 5, 2 / 6, -3 / 1),
    # wins the sixth column and is last in the first
    late = c(-4 / 2, 2 / 8, 3 / 9, 4 / 6, 5 / 7, 11 / 1)
  )
  # what is left of the sharpe formula
  scale <- sqrt(2) / 2 * sqrt(365)
  expect_equal(splits$winner, c("early", "steady", "steady", "steady", "steady", "late"))
  expect_equal(splits$in_sharpe, unname(c(hand["early", 1], hand["steady", 2:5], hand["late", 6])) * scale)
  # the other half of 1|2 is 3|4 and of 1|3 is 2|4 so the winner is read off the mirrored column
  expect_equal(splits$out_sharpe, unname(c(hand["early", 6], hand["steady", 5:2], hand["late", 1])) * scale)
  # steady is best again all four times and the other two drop to last
  expect_equal(splits$out_rank, c(1, 3, 3, 3, 3, 1))
  expect_equal(pbo_of(four_blocks(), 4), 2 / 6)
})

test_that("a winner exactly on the median counts as a miss and tied winners share a rank", {
  # with two blocks there are two splits and each block is one half
  # sharpes go up with the mean since every sd is the same
  up_down <- function(first, second) c(first - 1, first + 1, second - 1, second + 1)
  # a wins block 1 and is second of three in block 2 while c wins block 2 and is last in block 1
  pnl <- cbind(a = up_down(3, 2), b = up_down(2, 1), c = up_down(1, 3))
  splits <- cscv_splits(pnl, 2)
  expect_equal(splits$winner, c("a", "c"))
  expect_equal(splits$out_rank, c(2, 1))
  expect_equal(splits$below_median, c(TRUE, TRUE))
  # a and b tie in block 1 and come 4th and 1st of four in block 2 so they share rank 2.5
  tied <- cbind(a = up_down(3, 9), b = up_down(3, 1), c = up_down(1, 3), d = up_down(2, 4))
  expect_equal(cscv_splits(tied, 2)$out_rank[1], 2.5)
  # the same whichever is listed first
  expect_equal(cscv_splits(tied[, c("b", "a", "c", "d")], 2)$out_rank[1], 2.5)
})

test_that("both halves are scored on exactly the days they should be", {
  set.seed(5)
  # 27 days in 6 blocks do not divide evenly
  pnl <- noise_pnl(27, 5)
  block <- day_blocks(27, 6)
  expect_equal(as.vector(table(block)), c(5, 5, 5, 4, 4, 4))
  splits <- cscv_splits(pnl, 6)
  expect_equal(nrow(splits), 20)
  for (i in seq_len(nrow(splits))) {
    inside <- block %in% as.integer(strsplit(splits$in_blocks[i], "|", fixed = TRUE)[[1]])
    first <- apply(pnl[inside, ], 2, annualised_sharpe)
    second <- apply(pnl[!inside, ], 2, annualised_sharpe)
    expect_equal(splits$winner[i], names(which.max(first)))
    expect_equal(splits$out_sharpe[i], second[[which.max(first)]])
    # how many of the five it beat plus itself
    expect_equal(splits$out_rank[i], sum(second <= second[which.max(first)]))
  }
})

test_that("pure noise lands near one half", {
  set.seed(20240101)
  # one study is a rough guess since its splits share days so take the average of 200
  studies <- replicate(200, pbo_of(noise_pnl(160, 20), 8))
  expect_equal(mean(studies), 0.5, tolerance = 0.1)
  # four standard errors has to cover one half too
  expect_lt(abs(mean(studies) - 0.5), 4 * sd(studies) / sqrt(200))
})

test_that("a real edge is near zero and an edge that flips is near one", {
  set.seed(9)
  pnl <- noise_pnl(800, 20)
  edge <- pnl
  # a third of a standard deviation a day like in the deflated sharpe test
  edge[, 7] <- edge[, 7] + 1 / 3
  expect_lt(pbo_of(edge, 8), 0.05)
  # every setup is good in one half of the study and as bad in the other
  half <- rep(c(1, -1), each = 400)
  flips <- pnl + outer(half, rep(c(1, -1), 10))
  # with two blocks the winner of one half is always a loser in the other
  expect_equal(pbo_of(flips, 2), 1)
})

test_that("a missing sharpe leaves the answer empty and bad shapes are refused", {
  # the same profit every day has no sharpe
  pnl <- cbind(four_blocks(), fixed = 1)
  expect_true(all(is.na(cscv_splits(pnl, 4)$below_median)))
  # a book that never trades scores zero and is a setup like any other
  expect_false(anyNA(cscv_splits(cbind(four_blocks(), flat = 0), 4)$below_median))
  expect_error(cscv_splits(four_blocks(), 6), "too few")
  expect_error(cscv_splits(four_blocks()[, 1, drop = FALSE], 4), "fewer than two")
})

test_that("the summary adds up the splits and says how many tries the log has", {
  pnl <- four_blocks()
  dates <- as.Date("2024-06-01") + 0:3
  days <- data.table(strategy = rep(colnames(pnl), each = 4), delivery_date = rep(dates, 3), pnl = as.vector(pnl), mwh = 1)
  # one more try in the log than there are daily profits for
  log <- data.table(config_hash = c(colnames(pnl), "old"), test_start = "2024-06-01", test_end = "2024-06-04", test_sharpe = 1)
  out <- overfit_summary(overfit_splits(days, 4), days, log, 4)
  expect_equal(c(out$test_days, out$splits, out$trials, out$logged_trials), c(4, 6, 3, 4))
  expect_equal(out$pbo, 1 / 3)
  # the winner loses money in the two splits it gets wrong
  expect_equal(out$winner_loses, 1 / 3)
  # -3 + 5/3 + 3 + 7 + 5 - 2 is 35/3
  expect_equal(out$winner_out_sharpe, 35 / 3 / 6 * sqrt(2) / 2 * sqrt(365))
})
