# usage: Rscript scripts/score_ledger.R at any time of day
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

path <- "data/forward_ledger.csv"
cfg <- read_config("config.yml")
added <- run_scoring(cfg, path)
log <- read_ledger(path, cfg$timing$bid_deadline_hour)
scores <- read_scores(log, ledger_scores_path(path))
cat("scored", added, "more rows:", score_summary(log, scores), "\n")
