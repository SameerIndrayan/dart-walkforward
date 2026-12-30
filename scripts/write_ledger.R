# usage: Rscript scripts/write_ledger.R between midnight and 5 am new york time
library(data.table)
for (f in list.files("R", full.names = TRUE)) source(f)

# no date argument on purpose since only tomorrow can be written
path <- "data/forward_ledger.csv"
done <- run_ledger(read_config("config.yml"), path)
if (done$added == 0) {
  cat(as.character(done$day), "is already in the ledger so nothing was added\n")
} else {
  cat("wrote", done$added, "rows for", as.character(done$day), "\n")
}
cat(ledger_summary(read_ledger(path)), "\n")
