# usage: Rscript scripts/check_ledger.R [ledger.csv]
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

given <- commandArgs(TRUE)
path <- if (length(given) > 0) given[1] else "data/forward_ledger.csv"
# a typo in the path must not look like a clean ledger
if (length(given) > 0 && !file.exists(path)) stop("no such file: ", path)
problems <- ledger_problems(path)
if (length(problems) > 0) {
  cat(paste0("- ", problems), sep = "\n")
  # a failing status is what stops ci
  quit(status = 1)
}
cat("the chain holds:", ledger_summary(read_ledger(path)), "\n")
