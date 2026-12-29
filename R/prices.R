lbmp_header <- c(
  "Time Stamp", "Name", "PTID", "LBMP ($/MWHr)",
  "Marginal Cost Losses ($/MWHr)", "Marginal Cost Congestion ($/MWHr)"
)

parse_lbmp <- function(lines, zones) {
  # real time files quote every text field and day ahead files dont
  lines <- gsub('"', "", lines[nzchar(lines)], fixed = TRUE)
  header <- strsplit(lines[1], ",", fixed = TRUE)[[1]]
  if (!identical(header, lbmp_header)) {
    stop("lbmp header changed: ", lines[1])
  }
  raw <- data.table::fread(text = lines, header = TRUE)
  data.table::setnames(raw, c("stamp", "zone", "ptid", "price", "losses", "congestion"))
  # interface rows like pjm and h q are not load zones so drop them
  raw <- raw[zone %in% zones]
  if (!is.character(raw$stamp)) stop("could not read lbmp time stamps")
  out <- raw[, .(
    delivery_date = as.Date(substr(stamp, 1, 10), format = "%m/%d/%Y"),
    hour_local = as.integer(substr(stamp, 12, 13)),
    zone,
    price = as.numeric(price)
  )]
  # nyiso lists the repeated november hour in time order
  out[, occurrence := seq_len(.N), by = .(delivery_date, hour_local, zone)]
  out[]
}

read_zip_member <- function(zip_path, member) {
  # reads straight from the zip so nothing gets unpacked to disk
  con <- unz(zip_path, member)
  on.exit(close(con), add = TRUE)
  readLines(con, warn = FALSE)
}

read_lbmp_zip <- function(zip_path, zones) {
  members <- utils::unzip(zip_path, list = TRUE)$Name
  data.table::rbindlist(lapply(members, function(m) parse_lbmp(read_zip_member(zip_path, m), zones)))
}

combine_prices <- function(dam, rt) {
  key <- c("delivery_date", "hour_local", "occurrence", "zone")
  # keep hours that only one feed has so the quality check can see them
  both <- merge(
    dam[, c(key, "price"), with = FALSE],
    rt[, c(key, "price"), with = FALSE],
    by = key, all = TRUE, suffixes = c("_dam", "_rt")
  )
  data.table::setnames(both, c("price_dam", "price_rt"), c("dam", "rt"))
  both[]
}

read_price_month <- function(dam_zip, rt_zip, zones) {
  combine_prices(read_lbmp_zip(dam_zip, zones), read_lbmp_zip(rt_zip, zones))
}

read_extract <- function(paths) {
  data.table::rbindlist(lapply(paths, function(p) {
    data.table::fread(p, colClasses = list(Date = "delivery_date", integer = c("hour_local", "occurrence")))
  }))[, delivery_date := as.Date(delivery_date)][]
}
