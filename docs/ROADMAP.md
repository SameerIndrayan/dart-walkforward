# Roadmap

## Done in the foundation

- download, parse and check NYISO day-ahead and real-time prices
- one point-in-time signal (28 day average DART by zone and hour)
- walk-forward choice of the trading threshold, with a gap between training and test
- costs, two baselines and basic risk numbers
- `targets` pipeline, tests and CI on a small committed sample

## Done since

- a config change reruns only the steps that use that part of the config
- load forecasts are read as versions with their save time, and checked
- every bid is joined to the newest forecast saved before its deadline
- signals are declared in a registry and share one walk-forward and one leakage test
- second signal: same hour last week
- third signal: load forecast change from a week before
- volatility filter on every signal, with its cutoff picked on training days
- fourth and last planned signal: ridge regression on past gaps, load forecast changes and the calendar
- append-only log of every setup tried, with its settings, dates, results and hash
- block-bootstrap intervals for Sharpe, net profit per MWh and the difference from each baseline
- probabilistic and deflated Sharpe ratio, using the number of setups in the trial log
- probability of backtest overfitting from the daily profits of every logged setup
- cost sweep over the finished trades and the break-even cost of each strategy
- profit by zone and hour with a heatmap, turnover, and results without the best and worst days
- full 2021 to 2024 run of every signal, with its output files in git and a script that compares the README with them
- one-page HTML tear sheet, built from the sample in CI and from the full data locally
- script that captures the tear sheet for the README, with a test that fails when the picture is of an older page
- forward ledger that writes tomorrow's positions before the bid deadline, with a hash chain and a check in CI
- scores for ledger rows once both prices are out, a ledger panel on the tear sheet, and a nightly schedule for cron and launchd
- 2025 holdout opened once with frozen settings. The load signal failed
- README for the finished project: diagram of every module, CI badge, the command behind each number, what I learned and next steps
- v1.0.0: changelog with a dated entry, release notes, and a clean clone that runs from the README
- worked example on 14 real days that can be checked by hand

## Next, in this order

1. Turn on the nightly schedule and push the first ledger rows before their deadline.
2. Compare the ledger scores with the backtest once there are enough days.
3. Slippage that is higher in volatile hours.

## Rules that stay fixed

- The signal list and all settings are written down before the holdout is opened.
- The holdout was opened once and its result stays in the README. No setting is changed because of it.
- Every configuration tried is counted, including the ones that did badly.
