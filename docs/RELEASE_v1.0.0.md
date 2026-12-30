# dart-walkforward 1.0.0

Released 2026-12-30.

A walk-forward backtest of four simple signals on the gap between day-ahead and real-time power prices in New York. It uses hourly NYISO prices for 11 zones.

## Result

- On 2021 to 2024, the load forecast change signal made $392,697 after costs, with a Sharpe ratio of 1.34.
- It was the best of 40 setups. After correcting for that, its deflated Sharpe ratio is 0.070, and the usual bar is 0.95.
- 2022 alone made $406,120, so the other years together lost money.
- 2025 was opened once with frozen settings. The same signal lost $2,976, with a Sharpe ratio of -0.08.

So the study found no signal that can be shown to make money after costs.

## What is in it

- Price and load forecast loading with checksums and quality checks, also for days with 23 and 25 hours.
- Four signals that only see what was published before the 5 a.m. bid deadline, each with and without a volatility filter.
- Walk-forward testing with costs, two baselines, bootstrap intervals, a log of every setup and two overfitting checks.
- The 2025 holdout, with a record of when it was opened and a hash of its settings.
- A forward ledger with a hash chain, scripts to write and score it, and a nightly schedule.
- The output files, a one-page [tear sheet](tearsheet.html) and a check that the README agrees with the files.

## Fixed before the release

- Two identical runs now give the same trades. Floating point sums used to change the last digit.
- A day missing from both price files is now caught.
- Forecasts saved seconds after the deadline are no longer counted as on time by the timing script.

## Known limits

- The forward ledger has no rows yet, so there is no live record.
- The slippage of $0.25 per MWh is a guess and is the same in every hour.
- Every bid is assumed to clear and to have no effect on the price.
- 2021 to 2025 is used up. A new signal needs new test days.
- An R that compiles its packages, such as the one from conda, may fail to build duckdb.

The full list is in the [README](../README.md#limitations), and every change is in the [changelog](../CHANGELOG.md).

## Try it

Follow [How to run](../README.md#how-to-run). The sample needs no NYISO download.

## Cite it

> Sameer Indrayan, dart-walkforward, version 1.0.0, 2026-12-30. https://github.com/SameerIndrayan/dart-walkforward
