plist_text <- function() paste(readLines(repo_path("scripts", "dart-ledger.plist")), collapse = " ")

test_that("cron and launchd run the same script at the same times inside the window", {
  plist <- plist_text()
  pick <- function(key) {
    hits <- regmatches(plist, gregexpr(sprintf("<key>%s</key><integer>[0-9]+", key), plist))[[1]]
    as.integer(sub(".*>", "", hits))
  }
  # midnight to 5 am is when a row can be written
  expect_equal(pick("Hour"), 1:4)
  expect_equal(unique(pick("Minute")), 15)
  readme <- readLines(repo_path("README.md"), encoding = "UTF-8")
  expect_match(readme, "^15 1-4 \\* \\* \\* .*scripts/nightly\\.sh", all = FALSE)
  expect_match(plist, "/path/to/this/repo/scripts/nightly.sh", fixed = TRUE)
  expect_true(file.exists(repo_path("scripts", "nightly.sh")))
})

# a copy of the script with a fake Rscript that notes what it was asked to run
run_nightly <- function(failing) {
  dir <- withr::local_tempdir()
  dir.create(file.path(dir, "scripts"))
  file.copy(repo_path("scripts", "nightly.sh"), file.path(dir, "scripts"))
  fake <- file.path(dir, "Rscript")
  writeLines(c("#!/bin/sh", "echo \"$1\" >> asked.txt", sprintf("[ \"$1\" != \"%s\" ]", failing)), fake)
  Sys.chmod(fake, "755")
  withr::local_envvar(PATH = paste(dir, Sys.getenv("PATH"), sep = ":"))
  # started from another folder the way cron does it
  withr::local_dir(tempdir())
  status <- system2("sh", shQuote(file.path(dir, "scripts", "nightly.sh")), stdout = FALSE, stderr = FALSE)
  list(ok = status == 0, asked = readLines(file.path(dir, "asked.txt")))
}

test_that("a failed write does not stop the scoring and is still reported", {
  both <- c("scripts/write_ledger.R", "scripts/score_ledger.R")
  expect_equal(run_nightly("none"), list(ok = TRUE, asked = both))
  expect_equal(run_nightly("scripts/write_ledger.R"), list(ok = FALSE, asked = both))
  expect_equal(run_nightly("scripts/score_ledger.R"), list(ok = FALSE, asked = both))
})
