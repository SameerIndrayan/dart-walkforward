# usage: Rscript scripts/check_readme.R
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

results <- read_results("results", "data/trial_log.csv")
tables <- readme_tables(results)
facts <- readme_facts(results)
claims <- readme_claims(results)
problems <- c(
  check_readme(readLines("README.md", encoding = "UTF-8"), tables, facts, readme_settings()),
  sprintf("no longer true: %s", names(claims)[!claims])
)
if (length(problems) > 0) {
  cat(paste0("- ", problems), sep = "\n")
  # a failing status is what stops ci
  message(length(problems), " differences between README.md and the files in results")
  quit(status = 1)
}
cells <- sum(vapply(tables, length, integer(1)))
cat("README.md matches the results:", length(tables), "tables with", cells, "cells,", length(facts), "sentences and", length(claims), "claims\n")
