# usage: Rscript scripts/fetch_data.R [first_month last_month]
source("R/ingest.R")
cfg <- yaml::read_yaml("config.yml")
args <- commandArgs(trailingOnly = TRUE)
first <- if (length(args) >= 1) args[[1]] else cfg$data$first_month
last <- if (length(args) >= 2) args[[2]] else cfg$data$last_month
# holdout months only come in through scripts/run_holdout.R after the unlock
if (as.Date(last) >= as.Date(cfg$data$holdout_start)) stop("that range touches the holdout")

paths <- character()
for (month in as.character(month_sequence(first, last))) {
  for (feed in names(nyiso_feeds)) {
    paths <- c(paths, download_month(feed, month, "data/raw"))
  }
  message("have ", month)
}
data.table::fwrite(file_checksums(paths), "data/checksums.csv")
message(length(paths), " files, checksums in data/checksums.csv")
