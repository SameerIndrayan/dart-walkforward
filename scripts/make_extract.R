# usage: Rscript scripts/make_extract.R (needs data/raw from fetch_data.R)
library(data.table)
source("R/ingest.R")
source("R/prices.R")

zones <- c("N.Y.C.", "WEST")

cut <- function(month, first, last) {
  dam <- file.path("data/raw", feed_file_name("dam", month))
  rt <- file.path("data/raw", feed_file_name("rt", month))
  prices <- read_price_month(dam, rt, zones)[delivery_date >= as.Date(first) & delivery_date <= as.Date(last)]
  fwrite(prices, file.path("data/extract", paste0("prices_", first, "_", last, ".csv")))
}

# spring forward is march 10
cut("2024-03-01", "2024-03-01", "2024-03-31")
# fall back is november 3
cut("2024-11-01", "2024-11-01", "2024-11-04")
