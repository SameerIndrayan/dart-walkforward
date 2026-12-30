# usage: Rscript scripts/check_ledger.R [ledger.csv]
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

given <- commandArgs(TRUE)
path <- if (length(given) > 0) given[1] else "data/forward_ledger.csv"
# a typo in the path must not look like a clean ledger
if (length(given) > 0 && !file.exists(path)) stop("no such file: ", path)
problems <- ledger_problems(path)
# scores can only be compared with a ledger that holds up
if (length(problems) == 0) problems <- score_problems(read_ledger(path), ledger_scores_path(path))
if (length(problems) > 0) {
  cat(paste0("- ", problems), sep = "\n")
  # a failing status is what stops ci
  quit(status = 1)
}
log <- read_ledger(path)
cat("the chain holds:", ledger_summary(log), "\n")
cat("the scores fit:", score_summary(log, read_scores(log, ledger_scores_path(path))), "\n")
