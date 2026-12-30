# usage: Rscript scripts/unlock_holdout.R once and on the commit tagged holdout-freeze
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

path <- "data/holdout_unlock.csv"
opened <- unlock_holdout(read_config("config.yml"), path, "holdout-freeze")
record <- read_unlock(path)
cat(if (opened) "opened the holdout at" else "already open since", record$unlocked_at, "\n")
cat("settings", record$config_hash, "from commit", record$commit, "\n")
