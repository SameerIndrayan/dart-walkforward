# what the readme quotes and the csv files it has to agree with
result_files <- function() c("summary", "daily", "trials", "concentration", "exposure", "cost_sweep", "overfit", "fits", "overfit_winners", "notes")

read_results <- function(dir, log_path) {
  results <- lapply(stats::setNames(nm = result_files()), function(name) {
    path <- file.path(dir, paste0(name, ".csv"))
    if (!file.exists(path)) stop("missing results file: ", path)
    data.table::fread(path)
  })
  results$log <- read_trial_log(log_path)
  # name and value pairs so notes can be looked up like a list
  results$notes <- as.list(stats::setNames(results$notes$value, results$notes$name))
  results
}

# minus goes before the dollar sign
money <- function(x, digits = 0) {
  size <- formatC(round(abs(x), digits), format = "f", digits = digits, big.mark = ",")
  # a loss that rounds to nothing has no sign
  paste0(ifelse(round(x, digits) < 0, "-$", "$"), size)
}

plain <- function(x, digits = 2) {
  x <- round(x, digits)
  # adding zero turns -0 into 0
  formatC(x + 0, format = "f", digits = digits, big.mark = ",")
}

percent <- function(x, digits = 0) paste0(plain(100 * x, digits), "%")

# chances this close to 0 or 1 would round to something that is not true
chance <- function(x) ifelse(x < 0.001, "<0.001", ifelse(x > 0.999, ">0.999", plain(x, 3)))

small_words <- function(n) c("one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten")[n]

long_date <- function(day) paste(as.integer(format(day, "%d")), format(day, "%B %Y"))

with_range <- function(x, low, high, show) paste0(show(x), " (", show(low), " to ", show(high), ")")

cents <- function(x) money(x, 2)

# says what was fixed in one setup and what was picked
setup_label <- function(threshold, cutoff) {
  if (threshold == "Inf") return("Never trade")
  if (threshold != "picked") return(paste("Fixed threshold", threshold))
  if (cutoff == "none") return("Threshold picked in training")
  if (cutoff == "picked") return("Picked threshold, picked cutoff")
  paste0("Picked threshold, calmest ", percent(as.numeric(cutoff)))
}

# the word signal is dropped once a label gets longer
table_names <- function(strategies) unname(sub(" signal, ", ", ", strategy_labels())[strategies])

headline_table <- function(s) {
  data.table::data.table(
    Strategy = table_names(s$strategy), `MWh traded` = plain(s$mwh, 0), `Net P&L` = money(s$net_pnl),
    `Net per MWh` = cents(s$net_per_mwh), Sharpe = plain(s$sharpe), `Max drawdown` = money(s$max_drawdown),
    `95% daily shortfall` = money(s$es95), `Worst day` = money(s$worst_day), `Hit rate` = percent(s$hit_rate, 1)
  )
}

# every setup in the log with its result and nothing left out
trial_grid <- function(log) {
  rows <- unique(log, by = "config_hash", fromLast = TRUE)
  # a corrected row sits at the end of the log but keeps its old place in the table
  rows <- rows[match(unique(log$config_hash), config_hash)]
  rows <- rows[, .(setup = setup_label(threshold, cutoff), cell = paste0(money(test_net_pnl), " (", plain(test_sharpe), ")")), by = .(signal, config_hash)]
  # a setup logged under two settings would need two cells
  if (anyDuplicated(rows, by = c("signal", "setup"))) stop("one setup has several settings in the log and the table has room for one")
  out <- data.table::dcast(rows, factor(setup, levels = unique(setup)) ~ factor(signal, levels = unique(signal)), value.var = "cell")
  data.table::setnames(out, 1, "setup")
  if (anyNA(out)) stop("a signal is missing one of the setups")
  out[]
}

year_rows <- function(daily, name) {
  daily[strategy == name, .(mwh = sum(mwh), net = sum(pnl), sharpe = annualised_sharpe(pnl)), by = .(year = data.table::year(delivery_date))]
}

# what the cells of every results table should say without the header rows
readme_tables <- function(r) {
  s <- r$summary
  # the word signal is dropped once a label gets longer
  labels <- sub(" signal, ", ", ", strategy_labels())
  name <- unname(labels[s$strategy])
  signals <- names(signal_registry())
  own <- match(signals, s$strategy)
  twin <- match(filtered_name(signals), s$strategy)
  # baselines have no deflated sharpe and no gap to themselves
  picked <- s[!strategy %in% c("always_sell", "random")]
  chosen <- r$trials[chosen == TRUE]
  short <- sub(" signal$", "", name)
  years <- function(which) {
    y <- year_rows(r$daily, which)
    first <- min(r$daily$delivery_date)
    from <- ifelse(y$year == data.table::year(first), paste0(" (from ", as.integer(format(first, "%d")), format(first, " %B"), ")"), "")
    data.table::data.table(paste0(y$year, from), plain(y$mwh, 0), money(y$net), plain(y$sharpe))
  }
  gap <- function(metric, baseline, show) {
    column <- paste0(metric, "_minus_", baseline)
    with_range(picked[[column]], picked[[paste0(column, "_low")]], picked[[paste0(column, "_high")]], show)
  }
  at_cost <- function(cost) r$cost_sweep[cost_per_mwh == cost][match(s$strategy, strategy), money(net_pnl)]
  dropped_days <- function(side, count) r$concentration[dropped == side & days_each_side == count][match(s$strategy, strategy), money(net_pnl)]
  training <- r$log[threshold == "picked" & cutoff == "none"][match(signals, signal), train_sharpe]
  windows <- max(r$trials$fold)
  flat <- vapply(signals, function(x) chosen[strategy == x, sum(is.infinite(threshold))], numeric(1))
  limited <- vapply(filtered_name(signals), function(x) chosen[strategy == x, sum(cutoff_quantile < 1)], numeric(1))
  winners <- r$overfit_winners[, .(splits = sum(splits), missed = sum(missed)), by = signal][order(-splits)]
  winners <- rbind(winners, winners[, .(signal = "all", splits = sum(splits), missed = sum(missed))])
  data <- list(
    results = headline_table(s),
    intervals = data.table::data.table(
      name, with_range(s$sharpe, s$sharpe_low, s$sharpe_high, plain),
      with_range(s$net_per_mwh, s$net_per_mwh_low, s$net_per_mwh_high, cents)
    ),
    differences = data.table::data.table(
      labels[picked$strategy], gap("sharpe", "always_sell", plain), gap("sharpe", "random", plain),
      gap("net_per_mwh", "always_sell", cents), gap("net_per_mwh", "random", cents)
    ),
    load_years = years("forecast_change"),
    ridge_years = years("ridge"),
    training = data.table::data.table(short[own], plain(training), plain(s$sharpe[own]), paste(flat, "of", windows)),
    filter = data.table::data.table(
      short[own], paste(limited, "of", windows), plain(s$mwh[own] - s$mwh[twin], 0), money(s$net_pnl[own] - s$net_pnl[twin])
    ),
    costs = data.table::data.table(name, cents(s$break_even_cost), at_cost(0), at_cost(1), at_cost(2), cents(s$break_even_slippage)),
    turnover = data.table::data.table(
      name, plain(s$mwh_per_day, 1), percent(s$share_of_limit), money(s$day_ahead_value), percent(s$net_pnl / s$day_ahead_value, 2)
    ),
    dropped_days = data.table::data.table(
      name, dropped_days("none", 0), dropped_days("best", 1), dropped_days("best", 5), dropped_days("best", 10),
      dropped_days("worst", 1), dropped_days("worst", 5), dropped_days("worst", 10), dropped_days("both", 10)
    ),
    trials = trial_grid(r$log),
    deflated = data.table::data.table(labels[picked$strategy], plain(picked$sharpe), chance(picked$prob_sharpe), chance(picked$deflated_sharpe)),
    winners = data.table::data.table(
      sub(" signal$", "", c(labels, all = "All")[winners$signal]), plain(winners$splits, 0),
      paste0(plain(winners$missed, 0), " (", percent(winners$missed / winners$splits), ")")
    )
  )
  lapply(data, function(table) unname(as.matrix(table)))
}

# each table sits right under a line like <!-- table: results -->
find_table <- function(lines, name) {
  at <- which(trimws(lines) == paste0("<!-- table: ", name, " -->"))
  if (length(at) != 1) return(NULL)
  # blank lines are allowed between the marker and the table
  start <- at + which(nzchar(trimws(lines[-seq_len(at)])))[1]
  rows <- start - 1 + seq_len(sum(cumprod(startsWith(trimws(lines[start:length(lines)]), "|"))))
  # header and dashes come before the numbers
  if (length(rows) < 3) return(NULL)
  cells <- lapply(strsplit(gsub("^\\s*\\||\\|\\s*$", "", lines[rows]), "|", fixed = TRUE), trimws)
  list(rows = c(at, rows), header = cells[[1]], cells = cells[-(1:2)])
}

check_table <- function(name, found, expected) {
  if (is.null(found)) return(paste0("table ", name, ": not found in the readme"))
  if (length(found$cells) != nrow(expected)) {
    return(sprintf("table %s: readme has %d rows and the files have %d", name, length(found$cells), nrow(expected)))
  }
  if (any(lengths(c(list(found$header), found$cells)) != ncol(expected))) return(paste0("table ", name, ": wrong number of columns"))
  actual <- do.call(rbind, found$cells)
  wrong <- which(actual != expected, arr.ind = TRUE)
  sprintf("table %s, %s, %s: readme says %s and the files say %s", name, expected[wrong[, 1], 1], found$header[wrong[, 2]], actual[wrong], expected[wrong])
}

# a number with its sign dollar and percent and no full stop from the end of a sentence
number_pattern <- function() "-?\\$?[0-9][0-9,]*(\\.[0-9]+)?%?"

# what the readme says where only the numbers differ
closest_text <- function(text, fact) {
  words <- regmatches(fact, gregexpr(number_pattern(), fact, perl = TRUE), invert = TRUE)[[1]]
  # the words are taken literally and any number may sit between them
  pattern <- paste0("\\Q", words, "\\E", collapse = number_pattern())
  hit <- regmatches(text, regexpr(pattern, text, perl = TRUE))
  if (length(hit) == 1) paste0("readme says \"", hit, "\"") else "no such sentence in the readme"
}

# lines of one ## section
section_rows <- function(lines, title) {
  start <- match(paste("##", title), lines)
  if (is.na(start)) stop("no section called ", title)
  after <- which(startsWith(lines, "## ") & seq_along(lines) > start)
  start:(c(after, length(lines) + 1)[1] - 1)
}

# the exact words and not part of a longer number so 1.34 does not match -1.34 or 1.345
exactly <- function(text) paste0("(?<![0-9$.,-])\\Q", text, "\\E(?![0-9%]|[.,][0-9])")

one_line <- function(lines) gsub("\\s+", " ", paste(lines, collapse = " "))

# problems as plain sentences and nothing when all is well
check_readme <- function(lines, tables, facts, settings = character(0), section = "Results") {
  found <- lapply(stats::setNames(nm = names(tables)), function(name) find_table(lines, name))
  problems <- unlist(Map(check_table, names(tables), found, tables), use.names = FALSE)
  text <- one_line(lines)
  present <- vapply(facts, function(fact) grepl(exactly(fact), text, perl = TRUE), logical(1))
  problems <- c(problems, vapply(facts[!present], function(fact) {
    paste0(closest_text(text, fact), " and the files say \"", fact, "\"")
  }, character(1), USE.NAMES = FALSE))
  # take out all that was checked and see if any number is left
  rows <- setdiff(section_rows(lines, section), unlist(lapply(found, `[[`, "rows")))
  rest <- one_line(lines[rows])
  # links and code have digits that are not results
  rest <- gsub("\\]\\([^)]*\\)|`[^`]*`", " ", rest)
  # longest first so a short one does not cut a longer one in half
  known <- c(facts, settings)
  for (piece in known[order(-nchar(known))]) rest <- gsub(exactly(piece), " ~ ", rest, perl = TRUE)
  loose <- gregexpr(paste0(".{0,40}", number_pattern(), ".{0,20}"), rest, perl = TRUE)
  c(problems, sprintf("number that nothing checks: \"%s\"", trimws(regmatches(rest, loose)[[1]])))
}
