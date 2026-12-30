# usage: Rscript scripts/check_readme.R
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

results <- read_results("results", "data/trial_log.csv")
tables <- readme_tables(results)
facts <- readme_facts(results)
# the same rule for the one run on 2025
held <- read_holdout("data/holdout_unlock.csv", "results")
primary <- read_config("config.yml")$holdout$primary
held_tables <- holdout_readme_tables(held, results$summary)
held_facts <- holdout_facts(held, results, primary)
learned <- learned_facts(results, held, primary)
claims <- c(readme_claims(results), holdout_claims(held, primary))
lines <- readLines("README.md", encoding = "UTF-8")
problems <- c(
  check_readme(lines, tables, facts, readme_settings()),
  check_readme(lines, held_tables, held_facts, holdout_settings(), "2025 holdout"),
  check_readme(lines, list(), learned, learned_settings(), "What I learned"),
  sprintf("no longer true: %s", names(claims)[!claims])
)
if (length(problems) > 0) {
  cat(paste0("- ", problems), sep = "\n")
  # a failing status is what stops ci
  message(length(problems), " differences between README.md and the files in results")
  quit(status = 1)
}
tables <- c(tables, held_tables)
facts <- c(facts, held_facts, learned)
cells <- sum(vapply(tables, length, integer(1)))
cat("README.md matches the results:", length(tables), "tables with", cells, "cells,", length(facts), "sentences and", length(claims), "claims\n")
