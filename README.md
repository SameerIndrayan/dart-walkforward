# dart-walkforward

[![ci](https://github.com/SameerIndrayan/dart-walkforward/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/SameerIndrayan/dart-walkforward/actions/workflows/ci.yml?query=branch%3Amain)

A walk-forward backtest of four simple trading signals on the New York power market, written in R. It uses real NYISO prices,
charges costs on every trade, and only lets each decision see prices and forecasts that were already published.

The best signal looked good on 2021 to 2024, but not after correcting for the number of tries. I then ran 2025 once with frozen settings, and it
[lost money](#2025-holdout).

This is version 1.0.0. See the [release notes](docs/RELEASE_v1.0.0.md) and the [changelog](CHANGELOG.md).

[docs/tearsheet.html](docs/tearsheet.html) has the whole study on one page. GitHub shows its source, so download it and open it in a browser.

![Top of the tear sheet: results table, training and test windows, and equity by signal with the first training window shaded](docs/img/tearsheet.png)

This is a browser capture of the top of that page, from the full 2021 to 2024 run. `Rscript scripts/screenshot.R` takes it.

## Problem

In New York's wholesale market the same megawatt-hour has two prices: one set the day before (day-ahead) and one set
on the day (real-time). A virtual trader bets on the gap, called DART (day-ahead minus real-time), and never delivers
any power. Bids are due by 5 a.m. on the day before delivery.

The question here is whether past gaps, or a change in the load forecast, predict tomorrow's gap for a zone and hour well
enough to make money after costs. Two things make it easy to fool yourself:

- using a price or forecast that was not out yet at 5 a.m.
- picking settings on the same days you report

## Approach

1. Load four years (2021 to 2024) of hourly day-ahead and real-time prices for 11 load zones.
2. Stop the run if any zone-hour is missing or repeated, from the first day of `first_month` to the last day of `last_month`. Days with 23 or 25 hours are handled. NYISO's daily load
   forecasts are read and checked the same way, each with the time it was saved. Every bid is
   joined to the newest forecast saved before its deadline.
3. Build four signals for each zone and hour, using only what was published before the bid deadline:
   - **Lagged DART**: the average gap over the last 28 fully published days. For delivery on day D that window ends on D-2.
   - **Same hour last week**: the gap in the same hour on day D-7.
   - **Load forecast change**: how many percent the load forecast for this hour is above or below the forecast for the
     same hour on day D-7. Each is the forecast known when that day's bid was due. If load is going up, buy day-ahead,
     because a demand surprise should push the real-time price up. If it is going down, sell.
   - **Ridge regression**: a linear model that combines ten inputs: three past gaps, two load forecast changes, the hour and
     weekend or not. It predicts the gap in dollars, and it is fitted again for every test window.

   Each signal is declared in `R/signals.R` with its settings fixed in `config.yml`. The run stops if a signal is in one
   place and not the other.
4. Test each signal the same way. Every 30 days, look at the previous 180 days and choose how big the signal has to be before trading. The choices are
   $0, $1, $2, $5, or never trade. For the load signal the same numbers are percentages. Two days are skipped between the training and test windows.
   Ridge splits the 180 days: it fits on the first 118, skips 2, and uses the last 60 to choose how strongly to shrink the
   weights (lambda) and the threshold. Inputs are scaled with the averages and spreads of the 118 fit days only.
5. Test each signal a second time with a volatility filter. It stands aside when the gap for that zone and hour has swung
   too much over the last 28 published days. "Too much" is a dollar cutoff worked out on the training days only: the
   choices keep the calmest 50%, 75% or 90% of training hours, or use no filter. I had this idea after seeing the December 2022
   loss, so it is not a fair test on 2022.
6. Trade 1 MW per zone and hour. Sell day-ahead if the signal is positive, buy if negative. Charge $0.3833 per MWh: the
   $0.1333 NYISO fee for 2024 plus $0.25 of slippage, which is my assumption.
7. Compare with two baselines on the same days: always sell day-ahead, and a random direction.
8. Put a 95% interval on the Sharpe ratio, the net profit per MWh and the difference from each baseline. The 1,279 test days
   are redrawn 10,000 times in blocks of 14 days, and every strategy gets the same days each time.
9. Correct each Sharpe ratio for the number of setups tried (the deflated Sharpe ratio), using the count in the trial log and the
   skew and kurtosis of the daily profits.
10. Estimate the probability of backtest overfitting. Cut the test days into 16 blocks, pick the best of the 40 setups on 8 of them,
    and see where it ranks on the other 8. Do this for all 12,870 ways to split the blocks.
11. Keep the same trades, charge them other costs from $0 to $4 per MWh, and work out the cost where net profit is zero.
12. Add up profit by zone and hour, measure turnover, and take out the best and worst 1, 5 and 10 days to see how much is left.
13. Put it all on one HTML page: equity, drawdown, the zone and hour heatmap, the cost curve and every setup tried, with the training and test
    days marked.

2025 was kept as a holdout. The settings were frozen in a tagged commit and then 2025 was opened once. The code refuses to run it with other settings.

14. Going forward, write tomorrow's positions to a ledger before the bid deadline, so they cannot be changed once prices are out. When both prices
    of that day are published, score them in a second file.

[docs/HOW_IT_WORKS.md](docs/HOW_IT_WORKS.md) walks through each step with small numbers.

To check the method by hand, [docs/WORKED_EXAMPLE.md](docs/WORKED_EXAMPLE.md) follows one zone and one hour over 14 real days, from the prices to the final loss.

## Architecture

```mermaid
flowchart TB
  config[config.R<br>reads and checks config.yml]
  subgraph ingest
    download[ingest.R<br>monthly zips and checksums]
    prices[prices.R<br>hourly prices by zone]
    forecasts[forecasts.R<br>load forecasts with save time]
    hours[hours.R<br>23 and 25 hour days, bid deadline]
  end
  sample[(committed sample)]
  subgraph quality
    checks[quality.R<br>stops on missing or repeated hours]
  end
  subgraph pointintime
    joins[pointintime.R<br>DuckDB joins from the sql folder]
  end
  subgraph signals
    registry[signals.R<br>registry of the four signals]
    ridge[ridge.R<br>refit in each window]
  end
  subgraph walkforward
    windows[walkforward.R<br>windows and thresholds]
    filter[volatility.R<br>filter with a cutoff from training days]
  end
  subgraph execution
    trades[execution.R<br>positions and daily profit after costs]
    baselines[baselines.R<br>always sell, random]
    costs[costs.R<br>cost sweep and break-even]
  end
  subgraph risk
    numbers[risk.R<br>Sharpe, drawdown, shortfall]
    exposure[exposure.R<br>zones, hours, best and worst days]
  end
  subgraph overfit
    log[triallog.R<br>append-only log of every setup]
    deflated[overfit.R<br>deflated Sharpe]
    splits[cscv.R<br>probability of overfitting]
    intervals[bootstrap.R<br>block bootstrap intervals]
  end
  subgraph holdout
    unlock[unlock.R<br>record with time and settings hash]
    year[holdout.R<br>frozen signals on 2025, run once]
  end
  subgraph ledger
    live[live.R<br>newest prices and forecasts]
    forward[forward.R<br>positions for tomorrow]
    chain[ledger.R<br>hash chain]
    scores[scores.R<br>profit once prices are out]
  end
  subgraph report
    tables[results.R<br>strategy tables and equity figure]
    sheet[tearsheet.R<br>one HTML page]
    picture[screenshot.R<br>picture of the page]
    committed[(output files<br>committed in results)]
    lookup[readme_lookups.R<br>single numbers from the files]
    facts[readme_facts.R<br>backtest sentences]
    heldtext[holdout_readme.R<br>2025 table and sentences]
    check[readme.R<br>compares the README with the files]
  end
  config -->|settings for every step| download
  config -->|settings hash| unlock
  download --> prices
  download --> forecasts
  hours --> prices
  hours --> forecasts
  sample --> prices
  sample --> forecasts
  prices --> checks
  forecasts --> checks
  checks -->|only what was out before the deadline| joins
  registry -->|which SQL file and settings| joins
  joins -->|signal values| windows
  joins -->|ridge inputs| ridge
  ridge --> windows
  joins -->|recent swings| filter
  windows -->|chosen thresholds| filter
  windows --> trades
  filter --> trades
  trades --> tables
  baselines --> tables
  tables --> costs
  tables --> numbers
  trades --> exposure
  tables --> intervals
  windows -->|every setup| log
  filter -->|every setup| log
  log -->|number of tries| deflated
  tables --> deflated
  log --> splits
  costs --> committed
  numbers --> committed
  exposure --> committed
  intervals --> committed
  deflated --> committed
  splits --> committed
  unlock --> year
  windows -->|same code| year
  year --> committed
  live --> forward
  windows -->|same code| forward
  forward --> chain
  chain --> scores
  live --> scores
  committed --> sheet
  chain --> sheet
  scores --> sheet
  sheet --> picture
  committed --> lookup
  lookup --> facts
  committed --> heldtext
  facts --> check
  heldtext --> check
```

Each box is one file in `R/`, grouped by the modules in [docs/DESIGN.md](docs/DESIGN.md), and a test fails if a file is missing here. The two round boxes are data.
The arrows show the main flow and leave out small helpers.

`targets` runs these steps from `_targets.R` and skips the ones whose inputs did not change. The
point-in-time joins are in `sql/`: one file per signal, `volatility.sql` for the filter and `bid_forecast.sql` for the forecasts. The forward ledger is not a pipeline
step. Two scripts write and score it every night, and the tear sheet reads the result.

The holdout is not a step either, because a step can be rebuilt. `scripts/run_holdout.R` runs the same functions on 2025.

Each section of `config.yml` is tracked separately, so an edit reruns only the steps that use it:

| Change | What reruns |
|---|---|
| one monthly price file | that month, then everything after the quality check |
| one monthly forecast file | that month, the forecast check and join, the load signal and ridge with their backtests, then results |
| `last_month` moved later | the new months, then everything after the quality checks |
| one signal under `signals` | that signal and its backtest, then results |
| `timing` | every signal and backtest, results, and the forecast join |
| `walkforward` | folds, ridge fits, backtests and results |
| `volatility_filter` | the filtered backtests and results, and volatility if its window changed |
| `execution` (size and costs) | backtests and results |
| `cost_sweep` | the sweep table and figure, and the tear sheet |
| `baseline` | results only |
| `bootstrap` | the intervals, `summary.csv` and the tear sheet |
| `overfit` | the overfitting check only |
| a new ledger row or score | the tear sheet |

Results include the trial log, so any change to the settings of a full run adds rows to `data/trial_log.csv`. More rows for the
same test days also redo the deflated Sharpe ratios.

On the full study, changing the slippage reads no prices again. The two slowest steps it does repeat are the intervals and the overfitting check, about 4 and 9
seconds on my laptop. This prints the time of each from the last run:

```sh
Rscript -e 'print(targets::tar_meta(names = c("interval_table", "split_table"), fields = "seconds"))'
```

## Results

Every declared signal is here, also the ones that lost money. Out of sample, 2 July 2021 to 31 December 2024 (1,279 days, 43 test windows), after costs. Produced by
`Rscript -e 'targets::tar_make()'` on the real NYISO files. The output files behind this page are committed in [`results/`](results), and
`Rscript scripts/check_readme.R` fails if a number in this section differs from them.
[Where the numbers come from](#where-the-numbers-come-from) has the command behind each table.

<!-- table: results -->
| Strategy | MWh traded | Net P&L | Net per MWh | Sharpe | Max drawdown | 95% daily shortfall | Worst day | Hit rate |
|---|---|---|---|---|---|---|---|---|
| Lagged DART signal | 116,431 | -$44,045 | -$0.38 | -0.45 | $112,503 | $3,263 | -$17,555 | 45.4% |
| Same hour last week | 71,604 | -$72,124 | -$1.01 | -0.97 | $100,378 | $3,044 | -$19,120 | 51.7% |
| Load forecast change | 159,235 | $392,697 | $2.47 | 1.34 | $36,820 | $4,053 | -$11,384 | 50.9% |
| Ridge regression | 85,655 | $235,527 | $2.75 | 0.71 | $68,176 | $4,663 | -$20,920 | 48.1% |
| Lagged DART, filtered | 86,823 | -$20,745 | -$0.24 | -0.32 | $54,660 | $2,220 | -$15,137 | 53.6% |
| Same hour last week, filtered | 65,286 | -$75,405 | -$1.15 | -1.09 | $99,195 | $2,709 | -$19,120 | 51.0% |
| Load forecast change, filtered | 144,322 | $345,333 | $2.39 | 1.23 | $36,820 | $3,380 | -$11,384 | 49.8% |
| Ridge regression, filtered | 63,500 | $47,441 | $0.75 | 0.33 | $35,993 | $3,165 | -$14,040 | 46.7% |
| Always sell day-ahead | 337,667 | -$172,492 | -$0.51 | -0.46 | $350,350 | $12,469 | -$148,163 | 55.2% |
| Random direction | 337,667 | -$108,225 | -$0.32 | -2.37 | $110,004 | $1,365 | -$3,510 | 29.9% |

![Cumulative net profit and loss of the four signals without and with the volatility filter, next to both baselines](docs/img/equity.png)

**How much could be luck?** The brackets are 95% block-bootstrap intervals. They are in `summary.csv` next to each number, in the
columns ending in `_low` and `_high`.

<!-- table: intervals -->
| Strategy | Sharpe | Net per MWh |
|---|---|---|
| Lagged DART signal | -0.45 (-2.06 to 1.39) | -$0.38 (-$2.10 to $1.09) |
| Same hour last week | -0.97 (-2.05 to 0.41) | -$1.01 (-$2.65 to $0.34) |
| Load forecast change | 1.34 (0.73 to 2.28) | $2.47 ($0.64 to $5.05) |
| Ridge regression | 0.71 (-0.43 to 1.43) | $2.75 (-$0.65 to $7.62) |
| Lagged DART, filtered | -0.32 (-1.68 to 1.38) | -$0.24 (-$1.48 to $0.96) |
| Same hour last week, filtered | -1.09 (-2.15 to 0.29) | -$1.15 (-$2.85 to $0.25) |
| Load forecast change, filtered | 1.23 (0.64 to 2.30) | $2.39 ($0.51 to $5.19) |
| Ridge regression, filtered | 0.33 (-0.95 to 1.14) | $0.75 (-$1.50 to $3.31) |
| Always sell day-ahead | -0.46 (-1.28 to 0.81) | -$0.51 (-$1.74 to $0.54) |
| Random direction | -2.37 (-4.89 to -0.72) | -$0.32 (-$0.47 to -$0.13) |

The next table is the strategy minus the baseline. An interval that includes zero means the gap could be luck.

<!-- table: differences -->
| Strategy | Sharpe minus always sell | Sharpe minus random | Net per MWh minus always sell | Net per MWh minus random |
|---|---|---|---|---|
| Lagged DART signal | 0.01 (-1.56 to 1.77) | 1.92 (-1.02 to 5.59) | $0.13 (-$1.30 to $1.48) | -$0.06 (-$1.91 to $1.47) |
| Same hour last week | -0.51 (-1.75 to 0.78) | 1.40 (-0.53 to 4.34) | -$0.50 (-$2.08 to $1.04) | -$0.69 (-$2.31 to $0.66) |
| Load forecast change | 1.79 (0.25 to 3.23) | 3.70 (2.20 to 6.64) | $2.98 ($0.35 to $6.64) | $2.79 ($1.03 to $5.25) |
| Ridge regression | 1.17 (-0.89 to 2.46) | 3.08 (1.68 to 5.75) | $3.26 (-$0.85 to $9.10) | $3.07 (-$0.29 to $7.80) |
| Lagged DART, filtered | 0.14 (-1.08 to 1.56) | 2.05 (-0.59 to 5.61) | $0.27 (-$0.68 to $1.23) | $0.08 (-$1.30 to $1.34) |
| Same hour last week, filtered | -0.63 (-1.89 to 0.68) | 1.28 (-0.66 to 4.23) | -$0.64 (-$2.32 to $0.92) | -$0.83 (-$2.52 to $0.56) |
| Load forecast change, filtered | 1.69 (0.16 to 3.17) | 3.60 (2.12 to 6.66) | $2.90 ($0.22 to $6.72) | $2.71 ($0.88 to $5.38) |
| Ridge regression, filtered | 0.79 (-1.29 to 2.08) | 2.69 (1.16 to 5.30) | $1.26 (-$1.56 to $4.67) | $1.07 (-$1.15 to $3.56) |

- Only the load signal, with and without the filter, has intervals above zero for both numbers and against both baselines. No
  other signal can be told apart from zero, or from always selling.
- That does not prove the load signal. The intervals treat it as the only idea tried, and it is the best of 40 setups. The
  deflated Sharpe ratio [below](#40-setups-were-tried) corrects for that. The intervals also assume a year like 2022 is as likely to come back as it was in this sample. On 2023 and 2024 alone its Sharpe
  is -0.48, with an interval from -1.79 to 0.73.
- Ridge makes more per MWh than the load signal, but its interval runs from -$0.65 to $7.62. A few storm days decide it.
- Beating the random baseline on Sharpe is easy. It pays costs every hour and its daily profit is small and steady, so its
  Sharpe is very negative. A strategy that never trades would beat it by 2.37.
- I fixed the 14 day block and the seed before running this on the full study. Blocks of 1, 7, 28 and 56 days, and a second seed,
  move the ends of the intervals but not which side of zero the load signal's are on.

**The load forecast signal made money, but nearly all of it in 2022.** The total looks good and I would not trust it yet:

<!-- table: load_years -->
| Year | MWh traded | Net P&L | Sharpe |
|---|---|---|---|
| 2021 (from 2 July) | 41,657 | $4,621 | 0.33 |
| 2022 | 74,137 | $406,120 | 2.66 |
| 2023 | 26,928 | -$14,120 | -0.58 |
| 2024 | 16,513 | -$3,923 | -0.35 |

- One day, 24 December 2022, made $130,665, a third of the total. That was the winter storm. The load forecast was 12%
  above the week before, so the signal bought day-ahead at an average of $195, and real-time prices averaged $749.
- Without its best 20 days out of 1,279 it makes $6,477. Dropping only good days is a harsh test. Without the best 10 and
  the worst 10 it still makes $166,874.
- It made money in 19 of 42 months and on 50.9% of the days it traded. 18 of its
  best 20 days were in 2022.

**Combining features beat the average of past gaps, but not the load signal alone, and two days made most of the profit.**

<!-- table: ridge_years -->
| Year | MWh traded | Ridge net P&L | Sharpe |
|---|---|---|---|
| 2021 (from 2 July) | 5,531 | -$12,991 | -2.28 |
| 2022 | 53,599 | $276,798 | 1.61 |
| 2023 | 24,270 | -$27,983 | -0.78 |
| 2024 | 2,255 | -$297 | -0.15 |

- 23 and 24 December 2022 made $206,035 of the $235,527. Without its best 10 days it loses $95,280. Without the best 10
  and the worst 10 it makes $21,940.
- It is mostly the load signal again. When both trade the same hour they agree 77% of the time, and their daily profits have
  a correlation of 0.87.
- The model does not trust its inputs much. In 21 of 43 windows it chose the strongest shrinkage, which leaves almost only
  the average gap of the fit days. The load weights are negative (buy when load is high) in 34 and 30 of the 43 windows.
  Each past-gap weight is negative about half the time, so they add little.
- It has almost no skill at guessing the size of the gap. Its typical miss (root mean squared error) is $44.74, and always
  guessing zero gives $44.75.

**The two price signals lose money.** Before costs, lagged DART earned about half a cent per MWh, so almost any fee wipes
it out. Same hour last week lost $0.62 per MWh even before costs.

- The thresholds chosen in training looked good on the training days and not after. The first number is what I would
  have reported without walk-forward testing:

  <!-- table: training -->
  | Signal | Average training Sharpe | Out-of-sample Sharpe | Windows that chose not to trade |
  |---|---|---|---|
  | Lagged DART | 1.04 | -0.45 | 14 of 43 |
  | Same hour last week | 0.62 | -0.97 | 27 of 43 |
  | Load forecast change | 1.69 | 1.34 | 14 of 43 |
  | Ridge regression | 1.94 | 0.71 | 18 of 43 |

  The ridge training number covers only the 60 days that picked lambda and the threshold.

- One past day is a noisier guess than an average of 28. Same hour last week made money on 51.7% of the days it traded,
  but its losing days were larger. Its worst month was August 2022, at -$37,872.
- Most of the damage to lagged DART came in one month. It lost $93,879 in December 2022, when a winter storm pushed New York
  City real-time prices above $3,000. The other months together made money, but you cannot drop the bad month after
  seeing it.
- Always selling day-ahead won on 55% of days and still lost the most. A few price spikes cost more than all the small
  wins.

**The volatility filter helped one signal and hurt three.** It was built because of the December 2022 loss, so its effect
on that month is not evidence that it works.

<!-- table: filter -->
| Signal | Windows with a cutoff | MWh removed | Net P&L of the removed trades |
|---|---|---|---|
| Lagged DART | 23 of 43 | 29,608 | -$23,300 |
| Same hour last week | 5 of 43 | 6,318 | $3,281 |
| Load forecast change | 7 of 43 | 14,913 | $47,365 |
| Ridge regression | 10 of 43 | 22,155 | $188,086 |

- For lagged DART it cut the December 2022 loss from $93,879 to $47,311. In all the other months together the filter cost
  $23,267, and the signal still loses money.
- It reacts late. The storm hit on 23 December, and its prices were first usable for bids on 25 December. That
  day and the two before it still lost $35,455 with the filter on.
- For the load signal and ridge it mostly removed winning trades. They earn their money when prices are wild. On 24 December
  2022 ridge made $147,961 without the filter and $167 with it.
- The filter raised the average training Sharpe of lagged DART from 1.04 to 1.58. Out of sample it is -0.32.

### How much depends on the cost

$0.25 of the $0.3833 cost is a guess, so here are the same trades charged other costs. The break-even is the cost per MWh at which net
profit is zero. The last column takes off the $0.1333 fee, so it is the slippage a strategy could bear.

<!-- table: costs -->
| Strategy | Break-even cost | Net P&L at $0 | Net P&L at $1 | Net P&L at $2 | Break-even slippage |
|---|---|---|---|---|---|
| Lagged DART signal | $0.01 | $583 | -$115,848 | -$232,279 | -$0.13 |
| Same hour last week | -$0.62 | -$44,678 | -$116,282 | -$187,886 | -$0.76 |
| Load forecast change | $2.85 | $453,732 | $294,497 | $135,262 | $2.72 |
| Ridge regression | $3.13 | $268,358 | $182,703 | $97,048 | $3.00 |
| Lagged DART, filtered | $0.14 | $12,534 | -$74,289 | -$161,112 | $0.01 |
| Same hour last week, filtered | -$0.77 | -$50,381 | -$115,667 | -$180,953 | -$0.90 |
| Load forecast change, filtered | $2.78 | $400,651 | $256,329 | $112,007 | $2.64 |
| Ridge regression, filtered | $1.13 | $71,781 | $8,281 | -$55,219 | $1.00 |
| Always sell day-ahead | -$0.13 | -$43,064 | -$380,731 | -$718,398 | -$0.26 |
| Random direction | $0.06 | $21,203 | -$316,464 | -$654,131 | -$0.07 |

![Sharpe ratio of the four signals without and with the volatility filter at costs from 0 to 4 dollars per MWh, with a dot where each one breaks even](docs/img/cost_sweep.png)

- The slippage guess does not decide any result here. The load signal and ridge stay positive until slippage is more than ten times my
  $0.25. The filtered ridge has room for four times.
- The other rows lose money at $0.3833, and cheaper trading would not save them. Even with no slippage at all only the filtered lagged DART
  makes money, about $960 in total. A negative break-even means it loses before any cost.
- The room comes from 2022. The load signal's break-even is $5.86 in 2022, $0.23 over the other years together, and -$0.03 over 2023 and
  2024. Without 24 December 2022 it is $2.03 for the load signal and $1.41 for ridge.
- It is also uncertain. Adding $0.3833 to the net per MWh intervals above gives $1.02 to $5.43 for the load signal and -$0.27 to $8.00
  for ridge.
- The trades are frozen. With another cost, training might have picked other thresholds, so this is not the result of a new
  backtest. No cost was picked from the sweep, so it adds no setups to the trial log.
- `summary.csv` has the `break_even_cost` and `break_even_slippage` columns. Every cost in steps of $0.05 is in `results/cost_sweep.csv`.

### Where the profit comes from

![Heatmaps of net profit by zone and hour of the day for the four signals without the filter](docs/img/exposure.png)

Each square is one zone and one hour of the day over all 1,279 test days. Zones run from the west of the state down to Long Island. The
squares of a strategy add up to its net P&L in the results table, and a test checks that.

- The load signal made money in 232 of its 264 squares. That is not 232 separate wins. The zones mostly win and lose on the same
  days: the typical correlation between two zones' daily profits is 0.77.
- Six hours, the ones starting at 6, 7, 8, 17, 18 and 19, made $201,203 of its $392,697 (51%) with 25% of its MWh. The six zones from Capital
  to Long Island made 77% with 56% of the MWh. West made $5,813.
- One day shows up here too. The hour starting at 8 made $50,821, and $23,808 without 24 December 2022.
- Lagged DART loses in the six zones from Capital to Long Island and makes $30,016 in the other five. I did not drop zones after
  seeing this, because that would be picking on the test days.

**Turnover.** Each position is closed at the real-time price on the same day, so nothing is carried over and turnover is just how much was traded.
The limit is 264 MWh a day (1 MW in 11 zones for 24 hours).

<!-- table: turnover -->
| Strategy | MWh per day | Share of the limit | Day-ahead value traded | Net P&L / value |
|---|---|---|---|---|
| Lagged DART signal | 91.0 | 34% | $5,696,760 | -0.77% |
| Same hour last week | 56.0 | 21% | $3,354,164 | -2.15% |
| Load forecast change | 124.5 | 47% | $8,907,952 | 4.41% |
| Ridge regression | 67.0 | 25% | $5,466,836 | 4.31% |
| Lagged DART, filtered | 67.9 | 26% | $3,956,073 | -0.52% |
| Same hour last week, filtered | 51.0 | 19% | $3,043,463 | -2.48% |
| Load forecast change, filtered | 112.8 | 43% | $7,786,402 | 4.44% |
| Ridge regression, filtered | 49.6 | 19% | $3,604,729 | 1.32% |
| Always sell day-ahead | 264.0 | 100% | $15,693,650 | -1.10% |
| Random direction | 264.0 | 100% | $15,693,650 | -0.69% |

**Without the best and worst days.** Net P&L after dropping whole days. Each strategy drops its own.

<!-- table: dropped_days -->
| Strategy | All days | No best 1 | No best 5 | No best 10 | No worst 1 | No worst 5 | No worst 10 | No best 10 or worst 10 |
|---|---|---|---|---|---|---|---|---|
| Lagged DART signal | -$44,045 | -$58,904 | -$97,901 | -$128,460 | -$26,490 | $25,815 | $57,772 | -$26,643 |
| Same hour last week | -$72,124 | -$77,837 | -$95,300 | -$110,910 | -$53,004 | -$12,404 | $20,789 | -$17,997 |
| Load forecast change | $392,697 | $262,032 | $146,204 | $84,785 | $404,082 | $440,267 | $474,787 | $166,874 |
| Ridge regression | $235,527 | $87,566 | -$24,255 | -$95,280 | $256,446 | $307,120 | $352,747 | $21,940 |
| Lagged DART, filtered | -$20,745 | -$28,392 | -$54,459 | -$73,331 | -$5,608 | $29,462 | $45,822 | -$6,764 |
| Same hour last week, filtered | -$75,405 | -$81,118 | -$97,686 | -$111,533 | -$56,285 | -$16,036 | $10,854 | -$25,275 |
| Load forecast change, filtered | $345,333 | $214,668 | $123,834 | $69,036 | $356,717 | $386,364 | $413,802 | $137,505 |
| Ridge regression, filtered | $47,441 | -$10,633 | -$68,884 | -$101,988 | $61,481 | $100,602 | $131,082 | -$18,347 |
| Always sell day-ahead | -$172,492 | -$193,902 | -$256,464 | -$317,317 | -$24,329 | $115,879 | $210,575 | $65,750 |
| Random direction | -$108,225 | -$123,777 | -$138,244 | -$148,677 | -$104,715 | -$92,084 | -$80,524 | -$120,977 |

- Ten days out of 1,279 made 78% of the load signal's profit. Nine of the ten were in 2022.
- Ridge loses money without its best five days, and the filtered ridge without its best one.
- A few days decide the losers too. Every strategy except random makes money once its ten worst days are gone. So dropping only bad
  days proves nothing, and dropping only good days is just as one-sided. Taking both ends off is fairer.
- With ten days off each end the load signal's Sharpe goes up, from 1.34 to 1.75. The big days add more swing than profit. This does not make the
  signal better, because nobody knows in advance which days to skip.
- `exposure.csv` has every strategy, zone and hour with MWh sold and bought. `concentration.csv` also has the 1 and 5 day rows for both ends, net per
  MWh and Sharpe. The turnover columns are in `summary.csv`. All are in `results/`.

### 40 setups were tried

A result picked from many tries looks better than it is, so the number of tries has to be known.
Every full run writes each setup to [`data/trial_log.csv`](data/trial_log.csv) with its settings, dates, average training
Sharpe, out-of-sample results and a hash of the setup. Each signal has ten:

| Setups per signal | Rows |
|---|---|
| one fixed threshold in every window ($0, $1, $2, $5, never trade) | 5 |
| threshold picked in training (the unfiltered row in the results table) | 1 |
| picked threshold with one fixed cutoff share in every window (50%, 75%, 90%) | 3 |
| picked threshold and picked cutoff (the filtered row in the results table) | 1 |

All 40 are below, also the ones that failed. Each cell is the out-of-sample net P&L after costs, with the Sharpe ratio in brackets:

<!-- table: trials -->
| Setup | Lagged DART | Same hour last week | Load forecast change | Ridge regression |
|---|---|---|---|---|
| Fixed threshold 0 | -$1,181 (-0.01) | -$309,937 (-1.04) | $372,164 (1.07) | $24,163 (0.07) |
| Fixed threshold 1 | $9,080 (0.07) | -$299,113 (-1.01) | $379,257 (1.10) | $135,914 (0.41) |
| Fixed threshold 2 | $2,356 (0.02) | -$289,507 (-0.98) | $389,247 (1.15) | $166,755 (0.60) |
| Fixed threshold 5 | -$35,543 (-0.37) | -$257,321 (-0.90) | $356,292 (1.18) | $78,511 (0.79) |
| Never trade | $0 (0.00) | $0 (0.00) | $0 (0.00) | $0 (0.00) |
| Threshold picked in training | -$44,045 (-0.45) | -$72,124 (-0.97) | $392,697 (1.34) | $235,527 (0.71) |
| Picked threshold, calmest 50% | -$6,267 (-0.27) | -$25,430 (-1.67) | $20,466 (0.43) | -$18,725 (-0.39) |
| Picked threshold, calmest 75% | $15,061 (0.34) | -$27,895 (-0.95) | $118,955 (1.13) | $25,530 (0.29) |
| Picked threshold, calmest 90% | $17,728 (0.26) | -$35,172 (-0.73) | $232,170 (1.14) | $102,788 (0.63) |
| Picked threshold, picked cutoff | -$20,745 (-0.32) | -$75,405 (-1.09) | $345,333 (1.23) | $47,441 (0.33) |

- 36 of the 40 ever trade, and 21 of those made money. The four "never trade" rows are all the same empty book.
- The best out-of-sample Sharpe of the 40 is the unfiltered load signal at 1.34. That is the number most likely to be
  flattered by luck.
- The fixed rows are there to be counted, not to choose from. Picking the best one now would be tuning on the test days.
- Rerunning adds nothing. If a code or data fix changes a result, a new row is added under the same hash and the old one stays.

**After correcting for the 40 tries, no signal is significant.** If none of the 40 setups had any skill, the best one would still
be expected to show a Sharpe of about 1.72, given how much the 40 differ. The load signal's 1.34 is below that.

<!-- table: deflated -->
| Strategy | Sharpe | Chance it is above 0 | Chance it is above 1.72 (deflated) |
|---|---|---|---|
| Lagged DART signal | -0.45 | 0.197 | <0.001 |
| Same hour last week | -0.97 | 0.015 | <0.001 |
| Load forecast change | 1.34 | >0.999 | 0.070 |
| Ridge regression | 0.71 | 0.984 | 0.001 |
| Lagged DART, filtered | -0.32 | 0.270 | <0.001 |
| Same hour last week, filtered | -1.09 | 0.005 | <0.001 |
| Load forecast change, filtered | 1.23 | >0.999 | 0.019 |
| Ridge regression, filtered | 0.33 | 0.758 | 0.001 |

- The usual bar is 0.95. These are the `prob_sharpe` and `deflated_sharpe` columns of `summary.csv`. The baselines were not picked
  from the tries, so they only get the first one.
- Do not read much into the first column. The load signal's daily profits have a skew of 21.6 and a kurtosis of 616 (a normal curve
  has 0 and 3), mostly because of 24 December 2022. The formula rewards big wins, so one lucky day makes it look more certain.
- The answer depends on how the tries are counted, but it stays under 0.95. Leaving out the four setups that never trade gives
  0.044. If the bar is set only by the noise in one Sharpe ratio, not by how much the 40 differ, it is 1.17 and the load
  signal gets 0.73.
- This does not prove the load signal is worthless. It says that these 40 tries are not enough evidence that it works.

**The probability of backtest overfitting is 0.28.** Pick the best of the 40 setups on half of the test days, and in 28% of the 12,870
splits it ranks at or below the median setup on the other half. Picking from pure noise gives about 0.50, and 0 would mean the
winner always holds up.

<!-- table: winners -->
| Best setup in the picking half comes from | Splits | At or below the median in the other half |
|---|---|---|
| Load forecast change | 10,388 | 1,330 (13%) |
| Lagged DART | 2,063 | 2,044 (99%) |
| Ridge regression | 246 | 79 (32%) |
| Same hour last week | 173 | 173 (100%) |
| All | 12,870 | 3,626 (28%) |

- The winner's average Sharpe falls from 1.60 in the half that picked it to 0.55 in the other half. In 29% of the splits it loses
  money there.
- It depends on where 2022 lands. Five of the 16 blocks are mostly or all 2022. With two or three of them in the picking half, the
  winner misses in 16% to 25% of the splits. With none it misses in 95%, and with all five in 71%.
- 0.28 is not strong evidence of skill. In 200 made-up studies of pure noise (20 setups, 8 blocks) 15% came out this low or lower.
- The number moves with the block count, which I fixed at 16 before running it. With 4, 8, 10 and 12 blocks it is 0.33, 0.20, 0.17
  and 0.16.
- This does not contradict the deflated Sharpe ratio. That one asks if the best Sharpe is more than luck. This one only asks if the
  best setup beats the middle of my own 40, and many of those lose money.
- The summary is in `results/overfit.csv`, and `output/raw/overfit_splits.csv` has every split with its winner's hash.

## 2025 holdout

The backtest above was finished before any 2025 file was downloaded. Then I wrote down which signal the verdict would be about and what would count as a pass, froze
the settings in the commit tagged `holdout-freeze`, and ran the year once. `Rscript scripts/run_holdout.R` made every number in this section.

**It failed. The load forecast change signal lost $2,976 in 2025 after costs, with a Sharpe ratio of -0.08 (95% interval -2.48 to 2.75).** To pass, it needed a profit
and an interval above zero.

<!-- table: holdout -->
| Strategy | MWh traded | Net P&L | Net per MWh | Sharpe | Sharpe 2021 to 2024 | 95% Sharpe interval | Max drawdown | Worst day |
|---|---|---|---|---|---|---|---|---|
| Lagged DART signal | 5,679 | $3,236 | $0.57 | 0.36 | -0.45 | -1.80 to 3.44 | $8,845 | -$4,464 |
| Same hour last week | 27,302 | $6,758 | $0.25 | 0.28 | -0.97 | -1.65 to 2.34 | $20,401 | -$10,421 |
| Load forecast change | 31,071 | -$2,976 | -$0.10 | -0.08 | 1.34 | -2.48 to 2.75 | $49,054 | -$13,854 |
| Ridge regression | 25,201 | -$76,188 | -$3.02 | -0.88 | 0.71 | -2.74 to 4.13 | $158,521 | -$69,558 |
| Lagged DART, filtered | 149 | -$274 | -$1.84 | -0.33 | -0.32 | -1.72 to 2.27 | $1,078 | -$688 |
| Same hour last week, filtered | 27,302 | $6,758 | $0.25 | 0.28 | -1.09 | -1.65 to 2.34 | $20,401 | -$10,421 |
| Load forecast change, filtered | 21,235 | -$12,609 | -$0.59 | -0.91 | 1.23 | -2.82 to 2.02 | $19,768 | -$6,218 |
| Ridge regression, filtered | 19,699 | $44,412 | $2.25 | 2.06 | 0.33 | -0.77 to 4.21 | $14,029 | -$5,623 |
| Always sell day-ahead | 96,360 | -$30,965 | -$0.32 | -0.30 | -0.46 | -2.52 to 3.34 | $166,154 | -$69,558 |
| Random direction | 96,360 | -$39,808 | -$0.41 | -3.74 | -2.37 | -5.40 to -2.27 | $41,543 | -$2,490 |

- Before costs the load signal made $8,933, or $0.29 per MWh, and the cost is $0.3833. So whatever edge was there did not pay for the trades.
- It lost $35,779 in January and February, made $34,329 in July and August, and stayed out in 6 of 13 windows.
- This fits what the yearly table already showed: 2023, 2024 and 2025 lost $14,120, $3,923 and $2,976. Nearly all of the profit is still from one year.
- The interval is wide. One year cannot prove the signal is worthless, only that it did not deliver when it counted.
- Ridge sold every zone and hour on the worst days. Four days, 23 to 25 June 2025 and 1 July 2025, cost ridge $145,804. Its whole year is -$76,188.
- The filtered ridge made $44,412 with a Sharpe of 2.06, the best row here. I do not count it as a success. It was not the signal I named, its interval starts at
  -0.77, and picking the best of eight rows afterwards is the mistake this test is meant to avoid.

**How it was opened.** The holdout was opened on 30 December 2026 at 12:18 UTC with settings hash `be9a43bf3268`. The record is in
[`data/holdout_unlock.csv`](data/holdout_unlock.csv). Running the unlock or the holdout with other settings stops with "refused", and a rerun that gives another result
cannot replace the first one.

- The 30 day windows keep counting from the backtest. The one that began on 13 December 2024 runs into the holdout, and only its 2025 days are scored. Later windows
  train on earlier parts of 2025, as a live trader would.
- One code change came after the unlock. The first try stopped at the quality check because two forecast files, from 6 February and 8 May, cover five days and not six.
  Nothing had been calculated yet. The check now asks for five days. No bid looks more than two days ahead, so no trade depends on it.
- Nothing in the settings may change because of this. The 2025 result is used up, so the only clean test left is the forward ledger below.

## Forward ledger

A backtest can always be tuned a little more. Positions written down before the prices exist cannot. `scripts/write_ledger.R` works out tomorrow's
positions for the four signals, with and without the volatility filter, and adds them to `data/forward_ledger.csv`. They are the positions the
backtest would hold that day, and a test compares the two.

**The ledger has no rows yet**, so it has no start date and no scores. The first ones come from the first scheduled run, and nothing is filled in for earlier
days. The last panel of the tear sheet shows the start date once there is one.

There is one row per strategy and zone, so 88 a day:

| Column | Meaning |
|---|---|
| `row`, `written_at` | row number, and the time of writing in UTC |
| `delivery_date`, `strategy`, `zone`, `position_mw` | what is traded and the size in each hour |
| `positions` | one letter per hour: `S` sells day-ahead, `B` buys, `.` is no trade |
| `threshold`, `cutoff` | what the training days picked |
| `settings_hash` | changes when a setting of that strategy changes |
| `prev_hash`, `row_hash` | hash of the row before, and of this row including `prev_hash` |

- `Rscript scripts/check_ledger.R` fails on an edited, removed, swapped, repeated or back-dated row, and CI runs it. The number of rows and the last hash
  are also in `data/forward_ledger_tip.csv`, because a chain alone cannot show that its last rows were cut off.
- `scripts/score_ledger.R` adds the profit of each row to `data/forward_ledger_scores.csv`. It never writes to the ledger file, so the original entry stays
  byte for byte the same, and a test checks that. A row is pending until its delivery day is over and every day-ahead and real-time price of its zone is out.
- A score has the row number and hash of its entry, the time, the MWh, the gross profit, the cost per MWh and the net profit. It is written once. If NYISO
  corrects a price later, the score stays. The check script also fails when a score does not fit its row or does not add up.
- Running the write script again for the same day adds nothing. After 5 a.m. New York time it refuses to write.
- It only downloads months from January 2026 on, so it never touches the 2025 holdout.
- The chain does not stop someone from rewriting the whole file with new hashes. The proof against that is outside the file: each night's rows have
  to be committed and pushed before the deadline.

## Where the numbers come from

| Numbers | Command | Files |
|---|---|---|
| Results tables `results`, `intervals`, `differences`, `costs`, `turnover`, `dropped_days`, `deflated` | `Rscript -e 'targets::tar_make()'` | `summary.csv`, `cost_sweep.csv`, `concentration.csv` |
| Tables per year or signal: `load_years`, `ridge_years`, `training`, `filter` | `Rscript -e 'targets::tar_make()'` | `daily.csv`, `trials.csv`, `fits.csv`, `summary.csv`, `data/trial_log.csv` |
| Table of all setups, `trials` | `Rscript -e 'targets::tar_make()'` | `data/trial_log.csv` |
| Zones, hours, probability of overfitting | `Rscript -e 'targets::tar_make()'` | `exposure.csv`, `overfit.csv` |
| Table `winners`, storm day prices, ridge agreement and error, other block counts, pure noise studies, late forecast files | `Rscript scripts/publish_results.R` | `overfit_winners.csv`, `notes.csv` |
| Everything about 2025, table `holdout` | `Rscript scripts/run_holdout.R` | `holdout_summary.csv`, `holdout_daily.csv`, `holdout_trials.csv` |
| When the holdout was opened, and the settings hash | `Rscript scripts/unlock_holdout.R` | `data/holdout_unlock.csv` |
| Ledger rows and scores, none so far | `Rscript scripts/check_ledger.R` | printed |
| Files downloaded: 144 for the study and 36 for the holdout | `wc -l data/checksums.csv data/checksums_holdout.csv` (one line more each for the header) | printed |
| Tables of the [worked example](docs/WORKED_EXAMPLE.md) | `Rscript scripts/worked_example.R` | printed |
| The 15 test days of the sample | `DART_CONFIG=config-extract.yml Rscript -e 'targets::tar_make()'` | `output/extract/daily.csv` |

- Files without a folder are in [`results/`](results). The name of a table is in a hidden comment above it in this file.
- Sentences that add up or divide these numbers are worked out again by `Rscript scripts/check_readme.R`.
- Settings such as windows, thresholds, blocks and costs were chosen and not measured. They are in [`config.yml`](config.yml), and the source of the $0.1333 fee
  is in [docs/DATA.md](docs/DATA.md).

## What I learned

- **A good backtest is weak evidence.** The load signal had a Sharpe of 1.34 on 2021 to 2024 and -0.08 in 2025. Corrected for the 40 tries it had
  scored 0.070 before I opened the holdout, and the usual bar is 0.95.
- **Look at where the profit comes from.** One day made 33% of the load signal's profit and ten days made 78%. The average hid that.
- **Winning often is not the same as making money.** Always selling day-ahead won on 55% of days and lost $172,492.
- **The date in a file name is not when it came out.** The forecast file named for a day is saved after bids for that day are due. Joining on the save time avoids
  using it too early.
- **Write the rule down before looking.** The filtered ridge made $44,412 in 2025, and without a signal named in advance I would have been tempted to report that one.
- **An idea that comes from the test data needs new data.** I built the volatility filter after seeing one bad month. It helped one signal and hurt three.
- **Small rounding can change trades.** Sums of floating point numbers came out slightly different between two identical runs, enough to move a signal across a
  threshold. Exact decimals in SQL fixed it.

## Next steps

1. Turn on the nightly schedule, so the ledger gets its first rows, and push them before each deadline.
2. Compare the ledger scores with the backtest once there are enough days. The signals and settings stay as they are until then.
3. Replace the flat $0.25 slippage with one that is higher in volatile hours, since real slippage is likely to be worst on storm days.

New signals would need new test days, because 2021 to 2025 is used up.

## How to run

You need git, R 4.5 and [pandoc](https://pandoc.org/installing.html), which turns the tear sheet into HTML. RStudio already includes pandoc, but a terminal may not
find that copy, so check that `pandoc --version` works. The `renv::restore()` line installs the locked package versions in a library for this project only. On Windows, use Git Bash for
the commands below.

```sh
git clone https://github.com/SameerIndrayan/dart-walkforward.git
cd dart-walkforward
Rscript -e 'renv::restore()'
Rscript tests/testthat.R
```

Use R from [CRAN](https://cran.r-project.org) on Mac and Windows. It gets ready-made packages. An R from conda compiles all of them, and on my Mac that failed
at duckdb.

Run offline on the small committed sample (two zones, March 2024 prices and forecasts):

```sh
DART_CONFIG=config-extract.yml Rscript -e 'targets::tar_make()'
```

It takes a few seconds and ends with a line that says `ended pipeline`. `output/extract/summary.csv` then has ten rows: four signals, the same four with the filter, and two
baselines. Same hour last week never trades in the sample, so its rows are zero.

Run the full study. This downloads 144 monthly files from NYISO the first time (96 of prices, 48 of forecasts):

```sh
Rscript -e 'targets::tar_make()'
```

Each run writes its tear sheet next to the other output files: `output/extract/tearsheet.html` for the sample and `output/raw/tearsheet.html` for the
full study. CI builds the sample one and keeps it, with a picture of it, as a download on the run page.

After a full run, copy its files to `results/`, its figures to `docs/img/` and the tear sheet to `docs/`, then compare the README with them. The second command needs no
download and CI runs it on every push:

```sh
Rscript scripts/publish_results.R
Rscript scripts/check_readme.R
```

Then take the picture at the top of this README again. This needs Chrome or Chromium. Set `CHROME_PATH` if it is not in a usual place:

```sh
Rscript scripts/screenshot.R
```

It opens `docs/tearsheet.html` without a window and saves everything above the Drawdown section as `docs/img/tearsheet.png`. The checksums of the page
and the picture go in `docs/img/tearsheet_source.csv`, and a test fails if the page changes and the picture was not taken again. To capture another
page, give both files: `Rscript scripts/screenshot.R output/extract/tearsheet.html output/extract/tearsheet.png`.

### The holdout

The holdout is already open, so this repeats the 2025 run and compares it with the saved files. The first command runs the same code on 2024 and checks it against the
backtest. The second downloads 36 more monthly files the first time:

```sh
Rscript scripts/run_holdout.R rehearse
Rscript scripts/run_holdout.R
```

`Rscript scripts/unlock_holdout.R` opened it. Now it only prints the record, or refuses if `config.yml` has changed.

### Daily schedule

Write tomorrow's positions, score the days that are over, then check both files. Writing only works between midnight and 5 a.m. New York time, when yesterday's prices are complete and bids
are still open:

```sh
Rscript scripts/write_ledger.R
Rscript scripts/score_ledger.R
Rscript scripts/check_ledger.R
```

`scripts/nightly.sh` runs the first two. It still scores old rows when tomorrow could not be written. Run it four times a night on a computer that is
awake and set to New York time. Runs after the first success add nothing. Make the folder for the log first with `mkdir -p output`.

**Linux, with cron.** Add these lines with `crontab -e`. Cron has a short `PATH`, so put the folder that `which Rscript` shows in it:

```
PATH=/usr/local/bin:/usr/bin:/bin
15 1-4 * * * sh /path/to/this/repo/scripts/nightly.sh >> /path/to/this/repo/output/nightly.log 2>&1
```

**Mac, with launchd.** [`scripts/dart-ledger.plist`](scripts/dart-ledger.plist) has the same four times. Fill in the folder and load it:

```sh
mkdir -p ~/Library/LaunchAgents
sed "s|/path/to/this/repo|$PWD|" scripts/dart-ledger.plist > ~/Library/LaunchAgents/dart-ledger.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dart-ledger.plist
```

`launchctl bootout gui/$(id -u)/dart-ledger` stops it again. If the computer is not on New York time, change the hours: 1 to 4 a.m. in New York is 10 p.m. to 1 a.m. in
California.

**Push before 5 a.m.** The rows only prove something once a copy is somewhere else. Neither schedule pushes for you. This cron line commits the ledger files and nothing
else, half an hour after each try. It needs a git login that works without a prompt:

```
45 1-4 * * * cd /path/to/this/repo && { git add data/forward_ledger*.csv && git commit -m "add ledger rows" -- data/forward_ledger*.csv; git push; }
```

The page in `docs/` does not follow the ledger by itself. Run the full study, `publish_results.R` and `screenshot.R` again to update it. Only the tear sheet step reruns.

The sample is only there to show that the code runs. Its 15 test days say nothing about the signals.

## Limitations

- Four signals and one filter so far. [docs/ROADMAP.md](docs/ROADMAP.md) lists what was built and in which order.
- Same hour last week and load forecast change were added after I had seen earlier results on these years, including the
  loss in December 2022. Their 7 days, and the buy-when-load-rises direction, were fixed before they were run and nothing
  was changed after. Every setup tried is in the trial log, and the deflated Sharpe ratio counts all of them.
- The trial log starts on 29 December 2026. The settings committed before that are the same ones, so their setups are in it, but
  anything run and not committed earlier would be missing. Ridge's five lambdas are not separate trials, because they were
  compared on forecast error and never on profit. They are in `fits.csv`.
- Ridge was on the plan from the start, but its load inputs were chosen after I had seen the load signal do well on these
  years. Its inputs, lambda list and 60 day split were committed before the full run and not changed after.
- Ridge minimises squared error, so one storm in the fit days can move every weight. Prices were not capped.
- The volatility filter was thought of after seeing December 2022. Its window and list of cutoffs were fixed before it was
  run, and each cutoff comes from training days, but the idea itself comes from the test period. Only new data can test it fairly.
- The load signal compares two forecasts. It does not measure how wrong a forecast turned out to be, and other traders
  can see the same public file.
- The intervals cover luck in which days came up. They do not cover the 40 tries (the deflated Sharpe does), a market that changes, or the choice of
  thresholds, which stay as picked. The random baseline is one set of coin flips.
- The deflated Sharpe formula assumes the days are independent and the tries are too. Neither is true: the load signal's profit
  has a correlation of 0.24 from one day to the next, and the ten setups of one signal are close copies. It also only counts
  the tries in the log.
- The overfitting check mixes the order of time, so a winner can be picked on 2024 and checked on 2021. Its 12,870 splits reuse the same
  1,279 days, so they are not separate experiments. The four "never trade" setups count too. Without them it is still 0.28.
- The $0.25 slippage is a guess. The cost sweep shows other values, but always the same one for every hour. Real slippage is likely to
  be worst on storm days, which is when the load signal and ridge earn their money. The 2024 fee is used for every year, and other settlement charges and collateral are
  left out.
- Every bid is assumed to clear and to have no effect on the price.
- The 11 zones move together, so this is much less than 11 independent bets.
- The README check compares text with files. It cannot tell if the files are right, and numbers that are settings are on a list in
  `R/readme_facts.R` and only checked by eye. The numbers in the other docs are not checked.
- The zone and hour totals and the dropped days are chosen by looking at the test results. They describe what happened and are not rules to trade on.
- The unlock record is a file in git. It stops an accidental second try and leaves a trace of a deliberate one, but it cannot prove that I never looked at 2025 prices
  elsewhere. They were public the whole time.
- The holdout is one year, with one summer and one winter. The verdict rule asks for a lot from 365 days: a real but small edge would often miss it.
- The forward ledger is empty, so there is no live record yet. A few weeks of it will say little either, because the profit so far came from a few days.
  A day NYISO never posts stays pending for good, and the page counts it. NYISO never posted hourly real-time prices for 19 days in July 2026, so those days are
  left out of its history and training.
- Prices are the ones NYISO posts today. If an old price was corrected later, the backtest sees the corrected one.
- Ten of the 1,461 forecast files carry a save time after the next day's bid deadline. If NYISO only saved them again,
  the first time is lost, so they count as late even if traders had an earlier copy. Those ten bids use the file from the day before.

Data source and terms are in [docs/DATA.md](docs/DATA.md).
