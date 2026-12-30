# sentences from the readme with every result worked out again from the files
readme_facts <- function(r) {
  # same order as the readme
  c(
    headline_facts(r), load_facts(r), ridge_facts(r), price_signal_facts(r), filter_facts(r), cost_facts(r),
    zone_facts(r), best_day_facts(r), trial_facts(r), deflated_facts(r), overfitting_facts(r), other_section_facts(r)
  )
}

headline_facts <- function(r) {
  days <- r$daily$delivery_date
  late_sharpe <- strategy_days(r, "forecast_change")[after_2022(delivery_date), annualised_sharpe(pnl)]
  c(
    sprintf("%s to %s (%s days, %d test windows)", long_date(min(days)), long_date(max(days)), plain(r$overfit$test_days, 0), max(r$trials$fold)),
    sprintf("it is the best of %d setups", r$overfit$trials),
    sprintf(
      "On 2023 and 2024 alone its Sharpe is %s, with an interval from %s to %s",
      plain(late_sharpe), plain(r$notes$late_sharpe_low), plain(r$notes$late_sharpe_high)
    ),
    sprintf("but its interval runs from %s", interval_text(r, "ridge", "net_per_mwh", cents)),
    sprintf("A strategy that never trades would beat it by %s", plain(-summary_value(r, "random", "sharpe")))
  )
}

load_facts <- function(r) {
  load <- "forecast_change"
  notes <- r$notes
  best <- best_days(r, load)
  months <- monthly_net(r, load)
  without_best <- summary_value(r, load, "net_pnl") - sum(best$pnl[1:20])
  c(
    sprintf("One day, %s, made %s, a third of the total", long_date(best$delivery_date[1]), money(best$pnl[1])),
    sprintf("The load forecast was %s above the week before", percent(notes$storm_load_change)),
    sprintf("bought day-ahead at an average of %s, and real-time prices averaged %s", money(notes$storm_day_ahead), money(notes$storm_real_time)),
    sprintf("Without its best 20 days out of %s it makes %s", plain(r$overfit$test_days, 0), money(without_best)),
    sprintf("Without the best 10 and the worst 10 it still makes %s", money(dropped_value(r, load, "both", 10))),
    sprintf(
      "It made money in %d of %d months and on %s of the days it traded",
      sum(months$net > 0), nrow(months), percent(summary_value(r, load, "hit_rate"), 1)
    ),
    sprintf("%d of its best 20 days were in 2022", sum(in_2022(best$delivery_date[1:20])))
  )
}

ridge_facts <- function(r) {
  notes <- r$notes
  windows <- max(r$trials$fold)
  storm_net <- net_on(r, "ridge", function(day) day %in% (storm_day() - 0:1))
  # both have the same days in the same order
  with_load <- stats::cor(strategy_days(r, "ridge")$pnl, strategy_days(r, "forecast_change")$pnl)
  weights <- r$fits[chosen == TRUE]
  c(
    sprintf("23 and 24 December 2022 made %s of the %s", money(storm_net), money(summary_value(r, "ridge", "net_pnl"))),
    sprintf("Without its best 10 days it loses %s", money(-dropped_value(r, "ridge", "best", 10))),
    sprintf("Without the best 10 and the worst 10 it makes %s", money(dropped_value(r, "ridge", "both", 10))),
    sprintf("they agree %s of the time", percent(notes$ridge_load_agree)),
    sprintf("their daily profits have a correlation of %s", plain(with_load)),
    sprintf("In %d of %d windows it chose the strongest shrinkage", sum(weights$lambda == max(r$fits$lambda)), windows),
    sprintf("(buy when load is high) in %d and %d of the %d windows", sum(weights$load_change < 0), sum(weights$load_vs_usual < 0), windows),
    sprintf("(root mean squared error) is %s, and always guessing zero gives %s", cents(notes$ridge_rmse), cents(notes$zero_rmse))
  )
}

price_signal_facts <- function(r) {
  week <- "same_hour_last_week"
  worst <- monthly_net(r, week)[order(net)][1]
  c(
    sprintf("Same hour last week lost %s per MWh even before costs", cents(-summary_value(r, week, "break_even_cost"))),
    sprintf("Same hour last week made money on %s of the days it traded", percent(summary_value(r, week, "hit_rate"), 1)),
    sprintf("Its worst month was %s, at %s", format(as.Date(paste0(worst$month, "-01")), "%B %Y"), money(worst$net)),
    sprintf("It lost %s in December 2022", money(-net_on(r, "lagged_dart", in_december_2022))),
    sprintf("Always selling day-ahead won on %s of days", percent(summary_value(r, "always_sell", "hit_rate")))
  )
}

filter_facts <- function(r) {
  dart <- "lagged_dart"
  filtered <- filtered_name(dart)
  other_months <- Negate(in_december_2022)
  filter_cost <- net_on(r, dart, other_months) - net_on(r, filtered, other_months)
  storm_days <- function(day) day >= storm_day() - 1 & day <= storm_day() + 1
  trained <- function(rule) r$log[signal == dart & threshold == "picked" & cutoff == rule, train_sharpe]
  c(
    sprintf(
      "it cut the December 2022 loss from %s to %s",
      money(-net_on(r, dart, in_december_2022)), money(-net_on(r, filtered, in_december_2022))
    ),
    sprintf("In all the other months together the filter cost %s", money(filter_cost)),
    sprintf("the two before it still lost %s with the filter on", money(-net_on(r, filtered, storm_days))),
    sprintf(
      "On 24 December 2022 ridge made %s without the filter and %s with it",
      money(net_on(r, "ridge", on_storm)), money(net_on(r, "ridge_filtered", on_storm))
    ),
    sprintf(
      "training Sharpe of lagged DART from %s to %s. Out of sample it is %s",
      plain(trained("none")), plain(trained("picked")), plain(summary_value(r, filtered, "sharpe"))
    )
  )
}

cost_facts <- function(r) {
  load <- "forecast_change"
  # my own guess for the slippage
  slippage <- 0.25
  charged <- charged_cost(r)
  no_slippage <- summary_value(r, "lagged_dart_filtered", "net_pnl") + slippage * summary_value(r, "lagged_dart_filtered", "mwh")
  # the interval is after costs so the cost goes back on
  even_range <- function(name) interval_text(r, name, "net_per_mwh", cents, shift = charged)
  c(
    sprintf("%s of the %s cost is a guess", cents(slippage), money(charged, 4)),
    sprintf("lose money at %s", money(charged, 4)),
    sprintf("makes money, about %s in total", money(round(no_slippage, -1))),
    sprintf(
      "break-even is %s in 2022, %s over the other years together, and %s over 2023 and 2024",
      cents(even_on(r, load, in_2022)), cents(even_on(r, load, Negate(in_2022))), cents(even_on(r, load, after_2022))
    ),
    sprintf(
      "Without 24 December 2022 it is %s for the load signal and %s for ridge",
      cents(even_on(r, load, Negate(on_storm))), cents(even_on(r, "ridge", Negate(on_storm)))
    ),
    sprintf(
      "Adding %s to the net per MWh intervals above gives %s for the load signal and %s for ridge",
      money(charged, 4), even_range(load), even_range("ridge")
    )
  )
}

zone_facts <- function(r) {
  # one row per zone and hour
  squares <- r$exposure[strategy == "forecast_change"]
  dart <- r$exposure[strategy == "lagged_dart"]
  # capital zone down to long island
  east <- c("CAPITL", "HUD VL", "MILLWD", "DUNWOD", "N.Y.C.", "LONGIL")
  in_east <- squares$zone %in% east
  in_peak <- squares$hour_local %in% c(6, 7, 8, 17, 18, 19)
  winning <- sum(squares$net_pnl > 0)
  c(
    sprintf("over all %s test days", plain(r$overfit$test_days, 0)),
    sprintf(
      "The limit is %s MWh a day (1 MW in %d zones for 24 hours)",
      plain(summary_value(r, "always_sell", "mwh_per_day"), 0), data.table::uniqueN(r$exposure$zone)
    ),
    sprintf("made money in %d of its %d squares. That is not %d separate wins", winning, nrow(squares), winning),
    sprintf("the typical correlation between two zones' daily profits is %s", plain(r$notes$zone_correlation)),
    sprintf(
      "Six hours, the ones starting at 6, 7, 8, 17, 18 and 19, made %s of its %s (%s) with %s of its MWh",
      money(squares[in_peak, sum(net_pnl)]), money(summary_value(r, "forecast_change", "net_pnl")),
      percent(share_of(squares, in_peak, "net_pnl")), percent(share_of(squares, in_peak, "mwh"))
    ),
    sprintf(
      "to Long Island made %s with %s of the MWh. West made %s",
      percent(share_of(squares, in_east, "net_pnl")), percent(share_of(squares, in_east, "mwh")), money(squares[zone == "WEST", sum(net_pnl)])
    ),
    sprintf(
      "The hour starting at 8 made %s, and %s without 24 December 2022",
      money(squares[hour_local == 8, sum(net_pnl)]), money(r$notes$hour_8_without_storm)
    ),
    sprintf("and makes %s in the other five", money(dart[!zone %in% east, sum(net_pnl)]))
  )
}

best_day_facts <- function(r) {
  load <- "forecast_change"
  top <- best_days(r, load)[1:10]
  c(
    sprintf(
      "Ten days out of %s made %s of the load signal's profit",
      plain(r$overfit$test_days, 0), percent(sum(top$pnl) / summary_value(r, load, "net_pnl"))
    ),
    sprintf("%s of the ten were in 2022", tools::toTitleCase(small_words(sum(in_2022(top$delivery_date))))),
    sprintf(
      "the load signal's Sharpe goes up, from %s to %s",
      plain(summary_value(r, load, "sharpe")), plain(dropped_value(r, load, "both", 10, "sharpe"))
    )
  )
}

trial_facts <- function(r) {
  setups <- newest_setups(r)
  traded <- setups[test_mwh > 0]
  tried <- function(rows) tries_per_signal(setups, rows)
  picked <- setups$threshold == "picked"
  c(
    sprintf("%d setups were tried", r$overfit$trials),
    sprintf("All %d are below, also the ones that failed", nrow(setups)),
    sprintf("($0, $1, $2, $5, never trade) | %d |", tried(!picked)),
    sprintf("(the unfiltered row in the results table) | %d |", tried(picked & setups$cutoff == "none")),
    sprintf("in every window (50%%, 75%%, 90%%) | %d |", tried(!setups$cutoff %in% c("none", "picked"))),
    sprintf("(the filtered row in the results table) | %d |", tried(setups$cutoff == "picked")),
    sprintf("%d of the %d ever trade, and %d of those made money", nrow(traded), nrow(setups), sum(traded$test_net_pnl > 0)),
    sprintf("best out-of-sample Sharpe of the %d is the unfiltered load signal at %s", nrow(setups), plain(max(setups$test_sharpe)))
  )
}

deflated_facts <- function(r) {
  load <- function(column) summary_value(r, "forecast_change", column)
  tries <- r$overfit$trials
  traded <- newest_setups(r)[test_mwh > 0]
  pnl <- strategy_days(r, "forecast_change")$pnl
  shape <- pnl_shape(pnl)
  # same correction with another count or another spread of tries
  deflated <- function(count, spread) {
    probabilistic_sharpe(annualised_sharpe(pnl) / sqrt(days_per_year), lucky_sharpe(count, spread), length(pnl), shape$skew, shape$kurtosis)
  }
  # the log is per year and the formulas are per day
  traded_spread <- stats::sd(traded$test_sharpe) / sqrt(days_per_year)
  noise_spread <- 1 / sqrt(length(pnl) - 1)
  c(
    sprintf("After correcting for the %d tries, no signal is significant.** If none of the %d setups had any skill", tries, tries),
    sprintf(
      "expected to show a Sharpe of about %s, given how much the %d differ. The load signal's %s is below that",
      plain(load("lucky_sharpe")), tries, plain(load("sharpe"))
    ),
    sprintf("Chance it is above %s (deflated)", plain(load("lucky_sharpe"))),
    sprintf("have a skew of %s and a kurtosis of %s", plain(load("skew"), 1), plain(load("kurtosis"), 0)),
    sprintf("Leaving out the four setups that never trade gives %s", plain(deflated(nrow(traded), traded_spread), 3)),
    sprintf(
      "not by how much the %d differ, it is %s and the load signal gets %s",
      tries, plain(lucky_sharpe(tries, noise_spread) * sqrt(days_per_year)), plain(deflated(tries, noise_spread))
    ),
    sprintf("these %d tries are not enough evidence", tries)
  )
}

overfitting_facts <- function(r) {
  overfit <- r$overfit
  notes <- r$notes
  misses <- miss_rates(r)
  miss_with <- function(count) misses[blocks_2022 %in% count, rate]
  # two or three of the 2022 blocks on each side is close to an even cut
  even_cut <- miss_with(2:3)
  c(
    sprintf("The probability of backtest overfitting is %s", plain(overfit$pbo)),
    sprintf(
      "Pick the best of the %d setups on half of the test days, and in %s of the %s splits",
      overfit$trials, percent(overfit$pbo), plain(overfit$splits, 0)
    ),
    sprintf(
      "average Sharpe falls from %s in the half that picked it to %s in the other half. In %s of the splits it loses",
      plain(overfit$winner_in_sharpe), plain(overfit$winner_out_sharpe), percent(overfit$winner_loses)
    ),
    sprintf("%s of the %d blocks are mostly or all 2022", tools::toTitleCase(small_words(max(misses$blocks_2022))), overfit$blocks),
    sprintf(
      "winner misses in %s to %s of the splits. With none it misses in %s, and with all five in %s",
      percent(min(even_cut)), percent(max(even_cut)), percent(miss_with(0)), percent(miss_with(5))
    ),
    sprintf("%s is not strong evidence of skill", plain(overfit$pbo)),
    sprintf("In 200 made-up studies of pure noise (20 setups, 8 blocks) %s came out this low or lower", percent(notes$noise_this_low)),
    sprintf(
      "With 4, 8, 10 and 12 blocks it is %s, %s, %s and %s",
      plain(notes$pbo_4_blocks), plain(notes$pbo_8_blocks), plain(notes$pbo_10_blocks), plain(notes$pbo_12_blocks)
    ),
    sprintf("beats the middle of my own %d", overfit$trials)
  )
}

# numbers from outside the results section that come from the same files
other_section_facts <- function(r) {
  notes <- r$notes
  test_days <- plain(r$overfit$test_days, 0)
  splits <- plain(r$overfit$splits, 0)
  # the first value is lag zero
  next_day <- stats::acf(strategy_days(r, "forecast_change")$pnl, lag.max = 1, plot = FALSE)$acf[2]
  c(
    sprintf("The %s test days are redrawn", test_days),
    sprintf("pick the best of the %d setups on 8 of them", r$overfit$trials),
    sprintf("Do this for all %s ways to split the blocks", splits),
    sprintf("Its %s splits reuse the same %s days", splits, test_days),
    sprintf("has a correlation of %s from one day to the next", plain(next_day)),
    sprintf("Without them it is still %s", plain(notes$pbo_without_flat)),
    sprintf("%s of the %s forecast files carry a save time after", tools::toTitleCase(small_words(notes$late_forecast_files)), plain(notes$forecast_files, 0))
  )
}

# the what i learned section repeats numbers from both runs
learned_facts <- function(r, held, primary) {
  best <- best_days(r, primary)$pnl
  c(
    sprintf(
      "The load signal had a Sharpe of %s on 2021 to 2024 and %s in 2025",
      plain(summary_value(r, primary, "sharpe")), plain(summary_value(held, primary, "sharpe"))
    ),
    sprintf("Corrected for the %d tries it had scored %s before", r$overfit$trials, chance(summary_value(r, primary, "deflated_sharpe"))),
    sprintf("One day made %s of the load signal's profit and ten days made %s", percent(best[1] / sum(best)), percent(sum(best[1:10]) / sum(best))),
    sprintf(
      "won on %s of days and lost %s",
      percent(summary_value(r, "always_sell", "hit_rate")), money(-summary_value(r, "always_sell", "net_pnl"))
    ),
    sprintf("The filtered ridge made %s in 2025", money(summary_value(held, "ridge_filtered", "net_pnl")))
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
