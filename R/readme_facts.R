# sentences from the readme with every result worked out again from the files
readme_facts <- function(r) {
  daily <- r$daily
  notes <- r$notes
  exposure <- r$exposure
  s <- function(name, column) r$summary[strategy == name][[column]]
  days_of <- function(name) daily[strategy == name]
  # profit of the days that pass a test
  net_on <- function(name, test) days_of(name)[test(delivery_date), sum(pnl)]
  storm <- as.Date("2022-12-24")
  on_storm <- function(day) day == storm
  in_month <- function(month) function(day) format(day, "%Y-%m") == month
  december <- in_month("2022-12")
  later <- function(day) data.table::year(day) > 2022
  cut <- function(name, side, count, column = "net_pnl") {
    r$concentration[strategy == name & dropped == side & days_each_side == count][[column]]
  }
  # cost is on every mwh so adding it back gives the break-even of any set of days
  charged <- s("random", "break_even_cost") - s("random", "net_per_mwh")
  even_on <- function(name, test) days_of(name)[test(delivery_date), charged + sum(pnl) / sum(mwh)]
  even_range <- function(name) paste(cents(charged + s(name, "net_per_mwh_low")), "to", cents(charged + s(name, "net_per_mwh_high")))
  interval <- function(name, column, show) paste(show(s(name, paste0(column, "_low"))), "to", show(s(name, paste0(column, "_high"))))
  load <- "forecast_change"
  net <- s(load, "net_pnl")
  test_days <- r$overfit$test_days
  windows <- max(r$trials$fold)
  setups <- r$overfit$trials
  best <- days_of(load)[order(-pnl)]
  in_2022 <- function(count) best[seq_len(count), sum(data.table::year(delivery_date) == 2022)]
  months <- days_of(load)[, .(net = sum(pnl)), by = .(month = format(delivery_date, "%Y-%m"))]
  week_months <- days_of("same_hour_last_week")[, .(net = sum(pnl)), by = .(month = format(delivery_date, "%Y-%m"))][order(net)]
  weights <- r$fits[chosen == TRUE]
  negative <- function(column) sum(weights[[column]] < 0)
  # capital zone down to long island
  east <- c("CAPITL", "HUD VL", "MILLWD", "DUNWOD", "N.Y.C.", "LONGIL")
  peaks <- c(6, 7, 8, 17, 18, 19)
  book <- function(name) exposure[strategy == name]
  share <- function(table, rows, column) sum(table[rows][[column]]) / sum(table[[column]])
  loads <- book(load)
  storm_days <- function(day) day >= as.Date("2022-12-23") & day <= as.Date("2022-12-25")
  dart_gone <- net_on("lagged_dart", Negate(december)) - net_on("lagged_dart_filtered", Negate(december))
  trained <- function(share_name) r$log[signal == "lagged_dart" & threshold == "picked" & cutoff == share_name, train_sharpe]
  no_slippage <- s("lagged_dart_filtered", "net_pnl") + 0.25 * s("lagged_dart_filtered", "mwh")
  setups_run <- unique(r$log, by = "config_hash", fromLast = TRUE)
  traded <- setups_run[test_mwh > 0]
  # every signal has to have the same number of each kind
  tried_as <- function(rule) {
    count <- unique(eval(substitute(setups_run[rule, .N, by = signal]))$N)
    if (length(count) != 1) stop("signals were not tried the same number of times")
    count
  }
  f <- days_of(load)$pnl
  shape <- pnl_shape(f)
  # same correction with another count or another spread of tries
  deflated <- function(count, spread) {
    probabilistic_sharpe(annualised_sharpe(f) / sqrt(days_per_year), lucky_sharpe(count, spread), length(f), shape$skew, shape$kurtosis)
  }
  noise_only <- 1 / sqrt(length(f) - 1)
  misses <- r$overfit_winners[, .(rate = sum(missed) / sum(splits)), keyby = blocks_2022]
  miss_with <- function(count) misses[blocks_2022 %in% count, rate]
  pbo <- r$overfit$pbo
  c(
    # top of the results
    sprintf("%s to %s (%s days, %d test windows)", long_date(min(daily$delivery_date)), long_date(max(daily$delivery_date)), plain(test_days, 0), windows),
    sprintf("it is the best of %d setups", setups),
    sprintf("On 2023 and 2024 alone its Sharpe is %s, with an interval from %s to %s", plain(days_of(load)[later(delivery_date), annualised_sharpe(pnl)]), plain(notes$late_sharpe_low), plain(notes$late_sharpe_high)),
    sprintf("but its interval runs from %s", interval("ridge", "net_per_mwh", cents)),
    sprintf("A strategy that never trades would beat it by %s", plain(-s("random", "sharpe"))),
    # load signal
    sprintf("One day, %s, made %s, a third of the total", long_date(best$delivery_date[1]), money(best$pnl[1])),
    sprintf("The load forecast was %s above the week before", percent(notes$storm_load_change)),
    sprintf("bought day-ahead at an average of %s, and real-time prices averaged %s", money(notes$storm_day_ahead), money(notes$storm_real_time)),
    sprintf("Without its best 20 days out of %s it makes %s", plain(test_days, 0), money(net - sum(best$pnl[1:20]))),
    sprintf("Without the best 10 and the worst 10 it still makes %s", money(cut(load, "both", 10))),
    sprintf("It made money in %d of %d months and on %s of the days it traded", sum(months$net > 0), nrow(months), percent(s(load, "hit_rate"), 1)),
    sprintf("%d of its best 20 days were in 2022", in_2022(20)),
    # ridge
    sprintf("23 and 24 December 2022 made %s of the %s", money(net_on("ridge", function(day) day %in% (storm - 0:1))), money(s("ridge", "net_pnl"))),
    sprintf("Without its best 10 days it loses %s", money(-cut("ridge", "best", 10))),
    sprintf("Without the best 10 and the worst 10 it makes %s", money(cut("ridge", "both", 10))),
    sprintf("they agree %s of the time", percent(notes$ridge_load_agree)),
    sprintf("their daily profits have a correlation of %s", plain(stats::cor(days_of("ridge")$pnl, f))),
    sprintf("In %d of %d windows it chose the strongest shrinkage", sum(weights$lambda == max(r$fits$lambda)), windows),
    sprintf("(buy when load is high) in %d and %d of the %d windows", negative("load_change"), negative("load_vs_usual"), windows),
    sprintf("(root mean squared error) is %s, and always guessing zero gives %s", cents(notes$ridge_rmse), cents(notes$zero_rmse)),
    # price signals
    sprintf("Same hour last week lost %s per MWh even before costs", cents(-s("same_hour_last_week", "break_even_cost"))),
    sprintf("Same hour last week made money on %s of the days it traded", percent(s("same_hour_last_week", "hit_rate"), 1)),
    sprintf("Its worst month was %s, at %s", format(as.Date(paste0(week_months$month[1], "-01")), "%B %Y"), money(week_months$net[1])),
    sprintf("It lost %s in December 2022", money(-net_on("lagged_dart", december))),
    sprintf("Always selling day-ahead won on %s of days", percent(s("always_sell", "hit_rate"))),
    # filter
    sprintf("it cut the December 2022 loss from %s to %s", money(-net_on("lagged_dart", december)), money(-net_on("lagged_dart_filtered", december))),
    sprintf("In all the other months together the filter cost %s", money(dart_gone)),
    sprintf("the two before it still lost %s with the filter on", money(-net_on("lagged_dart_filtered", storm_days))),
    sprintf("On 24 December 2022 ridge made %s without the filter and %s with it", money(net_on("ridge", on_storm)), money(net_on("ridge_filtered", on_storm))),
    sprintf("training Sharpe of lagged DART from %s to %s. Out of sample it is %s", plain(trained("none")), plain(trained("picked")), plain(s("lagged_dart_filtered", "sharpe"))),
    # costs
    sprintf("%s of the %s cost is a guess", cents(0.25), money(charged, 4)),
    sprintf("lose money at %s", money(charged, 4)),
    sprintf("makes money, about %s in total", money(round(no_slippage, -1))),
    sprintf(
      "break-even is %s in 2022, %s over the other years together, and %s over 2023 and 2024",
      cents(even_on(load, function(day) data.table::year(day) == 2022)), cents(even_on(load, function(day) data.table::year(day) != 2022)), cents(even_on(load, later))
    ),
    sprintf("Without 24 December 2022 it is %s for the load signal and %s for ridge", cents(even_on(load, Negate(on_storm))), cents(even_on("ridge", Negate(on_storm)))),
    sprintf("Adding %s to the net per MWh intervals above gives %s for the load signal and %s for ridge", money(charged, 4), even_range(load), even_range("ridge")),
    # zones and hours
    sprintf("over all %s test days", plain(test_days, 0)),
    sprintf(
      "The limit is %s MWh a day (1 MW in %d zones for 24 hours)",
      plain(s("always_sell", "mwh_per_day"), 0), data.table::uniqueN(exposure$zone)
    ),
    sprintf("made money in %d of its %d squares. That is not %d separate wins", sum(loads$net_pnl > 0), nrow(loads), sum(loads$net_pnl > 0)),
    sprintf("the typical correlation between two zones' daily profits is %s", plain(notes$zone_correlation)),
    sprintf(
      "Six hours, the ones starting at 6, 7, 8, 17, 18 and 19, made %s of its %s (%s) with %s of its MWh",
      money(loads[hour_local %in% peaks, sum(net_pnl)]), money(net), percent(share(loads, loads$hour_local %in% peaks, "net_pnl")), percent(share(loads, loads$hour_local %in% peaks, "mwh"))
    ),
    sprintf("to Long Island made %s with %s of the MWh. West made %s", percent(share(loads, loads$zone %in% east, "net_pnl")), percent(share(loads, loads$zone %in% east, "mwh")), money(loads[zone == "WEST", sum(net_pnl)])),
    sprintf("The hour starting at 8 made %s, and %s without 24 December 2022", money(loads[hour_local == 8, sum(net_pnl)]), money(notes$hour_8_without_storm)),
    sprintf("and makes %s in the other five", money(book("lagged_dart")[!zone %in% east, sum(net_pnl)])),
    # best and worst days
    sprintf("Ten days out of %s made %s of the load signal's profit", plain(test_days, 0), percent(sum(best$pnl[1:10]) / net)),
    sprintf("%s of the ten were in 2022", tools::toTitleCase(small_words(in_2022(10)))),
    sprintf("the load signal's Sharpe goes up, from %s to %s", plain(s(load, "sharpe")), plain(cut(load, "both", 10, "sharpe"))),
    # tries
    sprintf("%d setups were tried", setups),
    sprintf("All %d are below, also the ones that failed", nrow(setups_run)),
    sprintf("($0, $1, $2, $5, never trade) | %d |", tried_as(threshold != "picked")),
    sprintf("(the unfiltered row in the results table) | %d |", tried_as(threshold == "picked" & cutoff == "none")),
    sprintf("in every window (50%%, 75%%, 90%%) | %d |", tried_as(!cutoff %in% c("none", "picked"))),
    sprintf("(the filtered row in the results table) | %d |", tried_as(cutoff == "picked")),
    sprintf("%d of the %d ever trade, and %d of those made money", nrow(traded), nrow(setups_run), sum(traded$test_net_pnl > 0)),
    sprintf("best out-of-sample Sharpe of the %d is the unfiltered load signal at %s", nrow(setups_run), plain(max(setups_run$test_sharpe))),
    sprintf("After correcting for the %d tries, no signal is significant.** If none of the %d setups had any skill", setups, setups),
    sprintf("expected to show a Sharpe of about %s, given how much the %d differ. The load signal's %s is below that", plain(s(load, "lucky_sharpe")), setups, plain(s(load, "sharpe"))),
    sprintf("Chance it is above %s (deflated)", plain(s(load, "lucky_sharpe"))),
    sprintf("have a skew of %s and a kurtosis of %s", plain(s(load, "skew"), 1), plain(s(load, "kurtosis"), 0)),
    sprintf("Leaving out the four setups that never trade gives %s", plain(deflated(nrow(traded), stats::sd(traded$test_sharpe) / sqrt(days_per_year)), 3)),
    sprintf(
      "not by how much the %d differ, it is %s and the load signal gets %s",
      setups, plain(lucky_sharpe(setups, noise_only) * sqrt(days_per_year)), plain(deflated(setups, noise_only))
    ),
    sprintf("these %d tries are not enough evidence", setups),
    # overfitting
    sprintf("The probability of backtest overfitting is %s", plain(pbo)),
    sprintf("Pick the best of the %d setups on half of the test days, and in %s of the %s splits", setups, percent(pbo), plain(r$overfit$splits, 0)),
    sprintf("average Sharpe falls from %s in the half that picked it to %s in the other half. In %s of the splits it loses", plain(r$overfit$winner_in_sharpe), plain(r$overfit$winner_out_sharpe), percent(r$overfit$winner_loses)),
    sprintf("%s of the %d blocks are mostly or all 2022", tools::toTitleCase(small_words(max(misses$blocks_2022))), r$overfit$blocks),
    sprintf("winner misses in %s to %s of the splits. With none it misses in %s, and with all five in %s", percent(min(miss_with(2:3))), percent(max(miss_with(2:3))), percent(miss_with(0)), percent(miss_with(5))),
    sprintf("%s is not strong evidence of skill", plain(pbo)),
    sprintf("In 200 made-up studies of pure noise (20 setups, 8 blocks) %s came out this low or lower", percent(notes$noise_this_low)),
    sprintf("With 4, 8, 10 and 12 blocks it is %s, %s, %s and %s", plain(notes$pbo_4_blocks), plain(notes$pbo_8_blocks), plain(notes$pbo_10_blocks), plain(notes$pbo_12_blocks)),
    sprintf("beats the middle of my own %d", setups),
    # numbers from other sections that come from the same files
    sprintf("The %s test days are redrawn", plain(test_days, 0)),
    sprintf("pick the best of the %d setups on 8 of them", setups),
    sprintf("Do this for all %s ways to split the blocks", plain(r$overfit$splits, 0)),
    sprintf("Its %s splits reuse the same %s days", plain(r$overfit$splits, 0), plain(test_days, 0)),
    sprintf("has a correlation of %s from one day to the next", plain(stats::acf(f, lag.max = 1, plot = FALSE)$acf[2])),
    sprintf("Without them it is still %s", plain(notes$pbo_without_flat)),
    sprintf("%s of the %s forecast files carry a save time after", tools::toTitleCase(small_words(notes$late_forecast_files)), plain(notes$forecast_files, 0))
  )
}

# the what i learned section repeats numbers from both runs
learned_facts <- function(r, held, primary) {
  s <- function(name, column) r$summary[strategy == name][[column]]
  after <- function(name, column) held$summary[strategy == name][[column]]
  best <- sort(r$daily[strategy == primary, pnl], decreasing = TRUE)
  c(
    sprintf("The load signal had a Sharpe of %s on 2021 to 2024 and %s in 2025", plain(s(primary, "sharpe")), plain(after(primary, "sharpe"))),
    sprintf("Corrected for the %d tries it had scored %s before", r$overfit$trials, chance(s(primary, "deflated_sharpe"))),
    sprintf("One day made %s of the load signal's profit and ten days made %s", percent(best[1] / sum(best)), percent(sum(best[1:10]) / sum(best))),
    sprintf("won on %s of days and lost %s", percent(s("always_sell", "hit_rate")), money(-s("always_sell", "net_pnl"))),
    sprintf("The filtered ridge made %s in 2025", money(after("ridge_filtered", "net_pnl")))
  )
}

learned_settings <- function() "the usual bar is 0.95"

# claims with no number in them that the files still have to support
readme_claims <- function(r) {
  s <- r$summary
  daily <- r$daily
  load <- c("forecast_change", "forecast_change_filtered")
  lows <- grep("_low$", names(s), value = TRUE)
  picked <- s[!strategy %in% c("always_sell", "random")]
  clear <- picked[, .(above = min(unlist(.SD)) > 0), by = strategy, .SDcols = lows][above == TRUE, strategy]
  fell <- picked[!endsWith(strategy, "_filtered"), sharpe] > picked[endsWith(strategy, "_filtered"), sharpe]
  dart_other <- daily[strategy == "lagged_dart" & format(delivery_date, "%Y-%m") != "2022-12", sum(pnl)]
  signals <- names(signal_registry())
  # one file left over from an older run would show up here
  close <- function(a, b) length(a) == length(b) && !anyNA(c(a, b)) && all(abs(a - b) < 0.01)
  logged <- function(rule) r$log[threshold == "picked" & cutoff == rule][match(signals, signal), test_net_pnl]
  no_worst <- r$concentration[dropped == "worst" & days_each_side == 10]
  c(
    "daily profits add up to the summary" = close(daily[, sum(pnl), by = strategy]$V1, s$net_pnl),
    "zones and hours add up to the summary" = close(r$exposure[, sum(net_pnl), by = strategy]$V1, s$net_pnl),
    "the summary has the profits in the trial log" =
      close(logged("none"), s[match(signals, strategy), net_pnl]) && close(logged("picked"), s[match(filtered_name(signals), strategy), net_pnl]),
    "only the load signal has every interval above zero" = setequal(clear, load),
    "no deflated sharpe reaches 0.95" = all(picked$deflated_sharpe < 0.95),
    "other block lengths and another seed keep the load signal above zero" = r$notes$other_intervals_low > 0,
    "the filter helped one signal and hurt three" = sum(fell) == 3,
    "one day is about a third of the load signal" = abs(daily[strategy == "forecast_change", max(pnl) / sum(pnl)] - 1 / 3) < 0.02,
    "lagged dart made money outside december 2022" = dart_other > 0,
    "lagged dart earned about half a cent before costs" = abs(s[strategy == "lagged_dart", break_even_cost] - 0.005) < 0.001,
    "new york city real-time went above 3000 in december 2022" = r$notes$december_nyc_high > 3000,
    "the load signal and ridge can pay over ten times the slippage" =
      all(s[strategy %in% c("forecast_change", "ridge"), break_even_slippage] > 10 * 0.25),
    "only random still loses without its ten worst days" = identical(no_worst[net_pnl < 0, strategy], "random"),
    "ridge loses without its best five days and filtered ridge without its best one" =
      r$concentration[strategy == "ridge" & dropped == "best" & days_each_side == 5, net_pnl] < 0 &&
        r$concentration[strategy == "ridge_filtered" & dropped == "best" & days_each_side == 1, net_pnl] < 0
  )
}

# numbers in the results section that were chosen by hand or are only names so no file can check them
readme_settings <- function() {
  c(
    # dates and names of years
    "a year like 2022", "nearly all of it in 2022", "because of the December 2022 loss",
    "The storm hit on 23 December", "usable for bids on 25 December", "The room comes from 2022",
    "mostly because of 24 December 2022", "It depends on where 2022 lands",
    # settings from config.yml
    "95% block-bootstrap intervals", "the 14 day block", "Blocks of 1, 7, 28 and 56 days",
    "covers only the 60 days", "an average of 28", "takes off the $0.1333 fee", "steps of $0.05",
    "costs from 0 to 4 dollars", "which I fixed at 16", "has the 1 and 5 day rows",
    # these two are arguments and the claims check what they say
    "ten times my $0.25", "real-time prices above $3,000",
    # facts about statistics and not about this study
    "The usual bar is 0.95", "it stays under 0.95", "(a normal curve has 0 and 3)", "gives about 0.50, and 0 would mean"
  )
}
