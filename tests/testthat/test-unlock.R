real_cfg <- function() read_config(repo_path("config.yml"))

unlock_path <- function(env = parent.frame()) file.path(withr::local_tempdir(.local_envir = env), "unlock.csv")

no_git <- function(tag, path) "abc123"

after_2025 <- function() ny_time("2026-06-01 12:00:00")

test_that("settings become one line per value in a fixed order", {
  settings <- list(b = list(y = c(0, 2, Inf), x = 28L), a = "WEST", c = list(list("u", "v")))
  expect_equal(settings_lines(settings), c("a=WEST", "b.x=28", "b.y=0|2|Inf", "c.1.1=u", "c.1.2=v"))
  # sha256 of a=1 newline b=2 worked out with shasum
  expect_equal(frozen_hash(list(b = 2L, a = 1)), "55c420c0f44ea4c6c84414bc15c0a2923ce2b03ae1e907fbcf20d131d735faff")
})

test_that("any setting that can move the result moves the hash", {
  base <- real_cfg()
  hash <- frozen_hash(base)
  changes <- list(
    list("execution", "slippage_per_mwh", 0.1), list("walkforward", "train_days", 181), list("bootstrap", "seed", 1),
    list("holdout", "primary", "ridge"), list("data", "zones", c("WEST", "NORTH")), list("volatility_filter", "min_days", 13)
  )
  for (change in changes) {
    other <- base
    other[[change[[1]]]][[change[[2]]]] <- change[[3]]
    expect_false(frozen_hash(other) == hash)
  }
  deeper <- base
  deeper$signals$ridge$lambdas[1] <- 0.02
  expect_false(frozen_hash(deeper) == hash)
  # new gaps in 2026 prices are not a choice about 2025
  later <- base
  later$ledger$no_realtime <- list()
  expect_equal(frozen_hash(later), hash)
})

test_that("a second unlock with different settings is refused", {
  path <- unlock_path()
  cfg <- real_cfg()
  expect_true(unlock_holdout(cfg, path, "freeze", after_2025(), no_git))
  before <- readLines(path)
  record <- read_unlock(path)
  # noon in new york in june is 4 pm utc
  expect_equal(record$unlocked_at, "2026-06-01T16:00:00Z")
  expect_equal(record$config_hash, frozen_hash(cfg))
  expect_equal(c(record$tag, record$commit, record$first_day, record$last_day), c("freeze", "abc123", "2025-01-01", "2025-12-31"))
  # same settings again changes nothing and keeps the first time
  expect_false(unlock_holdout(cfg, path, "freeze", ny_time("2026-07-01 12:00:00"), no_git))
  cheaper <- cfg
  cheaper$execution$slippage_per_mwh <- 0
  expect_error(unlock_holdout(cheaper, path, "freeze", after_2025(), no_git), "refused: the holdout was opened on 2026-06-01")
  expect_error(require_unlock(cheaper, path), "refused")
  expect_identical(readLines(path), before)
})

test_that("a year that is not over or a config without a holdout cannot be opened", {
  path <- unlock_path()
  expect_error(unlock_holdout(real_cfg(), path, "freeze", ny_time("2025-12-31 23:00:00"), no_git), "not over")
  expect_error(unlock_holdout(read_config(repo_path("config-extract.yml")), path, "freeze", after_2025(), no_git), "no holdout section")
  expect_false(file.exists(path))
})

test_that("a damaged record does not count as open", {
  path <- unlock_path()
  writeLines("unlocked_at,tag\n2026-01-01,x", path)
  expect_error(require_unlock(real_cfg(), path), "damaged")
})

test_that("git has to agree that the tagged commit is what runs", {
  withr::local_dir(withr::local_tempdir())
  # nothing from the settings of this computer
  withr::local_envvar(GIT_CONFIG_GLOBAL = "/dev/null", GIT_CONFIG_SYSTEM = "/dev/null")
  git <- function(...) system2("git", shQuote(c("-c", "user.name=t", "-c", "user.email=t@example.com", ...)), stdout = TRUE, stderr = TRUE)
  git("init")
  writeLines("a: 1", "config.yml")
  git("add", ".")
  git("commit", "-m", "one")
  expect_error(frozen_commit("freeze", "unlock.csv"), "no tag called freeze")
  git("tag", "freeze")
  expect_equal(frozen_commit("freeze", "unlock.csv"), git("rev-parse", "HEAD"))
  writeLines("a: 2", "config.yml")
  expect_error(frozen_commit("freeze", "unlock.csv"), "commit or undo")
  git("commit", "-am", "two")
  expect_error(frozen_commit("freeze", "unlock.csv"), "not the one tagged")
  # a record that was committed and then deleted still counts
  writeLines("x", "unlock.csv")
  git("add", ".")
  git("commit", "-m", "opened")
  git("rm", "unlock.csv")
  git("commit", "-m", "hide it")
  git("tag", "again")
  expect_error(frozen_commit("again", "unlock.csv"), "opened before")
})

test_that("the committed record belongs to the committed settings", {
  path <- repo_path("data", "holdout_unlock.csv")
  expect_equal(require_unlock(real_cfg(), path)$tag, "holdout-freeze")
  other <- real_cfg()
  other$execution$slippage_per_mwh <- 0
  expect_error(unlock_holdout(other, path, "holdout-freeze"), "refused")
})
