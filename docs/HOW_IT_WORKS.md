# How it works

## The trade

Say the day-ahead price for a zone at 5 p.m. is $40 and the real-time price turns out to be $30.

- Selling 1 MW day-ahead means you collect $40 and buy it back at $30. You make $10.
- Buying 1 MW day-ahead means you pay $40 and get $30 back. You lose $10.

So profit is `position * (day-ahead - real-time)`, with +1 for selling and -1 for buying. Cost comes off either way. With
a $0.50 cost the seller keeps $9.50. This is the example in `tests/testthat/test-execution.R`.

## What you are allowed to know

Bids for Wednesday are due at 5 a.m. on Tuesday. At that moment Tuesday has barely started, so its real-time prices do
not exist yet. The last full day you know is Monday.

Every price row gets an `available_at` time, and every delivery day gets a `bid_deadline`. The SQL join only accepts
history where `available_at <= bid_deadline`.

Two tests check this. One changes every price from the day before delivery onward and expects the position to stay the
same. The other changes a price that was known in time and expects the signal to move. The second one matters because a
signal that ignored all its inputs would pass the first.

## Forecast versions

NYISO forecasts the load for each hour up to six times, once a day. These are the real forecasts for 5 p.m. on 10 March
2024 in New York City:

| File named for | Saved at | Forecast |
|---|---|---|
| 8 March | 7 March, 8:41 a.m. | 5,002 MW |
| 9 March | 8 March, 7:21 a.m. | 5,020 MW |
| 10 March | 9 March, 7:31 a.m. | 5,107 MW |

The bid for 10 March was due on 9 March at 5 a.m. The 5,107 file came out two and a half hours after that, so a fair
backtest may only use 5,020. If the table kept just the latest forecast, the backtest would use a number no trader had.
So every version is kept, each with its save time.

The save time comes from the zip file. R shows it without seconds, which hid a small leak: a file saved at 5:00:18 looked
like 5:00, which would pass a 5 a.m. deadline. The code rounds up to the next minute instead.

## Picking the forecast for a bid

An ordinary join needs equal keys. Here the bid has a deadline and the forecast has a save time, and the two are never
equal. An as-of join handles this: among the versions for the same zone, day and hour, it takes the newest one with
`saved_at <= bid_deadline`. DuckDB has this built in as `ASOF JOIN`, and the query is `sql/bid_forecast.sql`.

Usually the answer is the file named for the day before delivery. Simply always taking that file would be wrong on ten
days. For example, the bid for 28 April 2024 was due on 27 April at 5:00:

| File named for | Saved at | In time? |
|---|---|---|
| 26 April | 25 April, 8:16 a.m. | yes, and it is the newest that is |
| 27 April | 27 April, 5:01 a.m. | no |

So that bid uses the 26 April file. If no version was in time, the bid stays in the table with a missing load, so it is
easy to see and count.

The leakage test in `tests/testthat/test-bid-forecasts.R` takes real forecasts and a made-up rule: sell if the load is
above a fixed level, buy if below. It then mirrors every forecast saved after the deadline around that level, so any
position that used one would flip. None do. A second test mirrors the forecast that was in time, and every position
flips. I also moved the deadline in the query a day later to check the test itself, and it failed as it should.

No signal uses the joined forecast yet.

## The signal

For one zone and hour, average the last 28 known DART values. If 5 p.m. in WEST has been $3 cheaper in real time, the
signal is +3 and the trade is to sell day-ahead.

## Walk-forward testing

The signal needs one setting: how large it has to be before it is worth trading. Choosing it on all the data and then
reporting results on the same data would be cheating, so the code moves through time:

```
train 180 days | skip 2 | test 30 days
               train 180 days | skip 2 | test 30 days
```

In each training window it tries $0, $1, $2, $5 and "never trade", and keeps the one with the best Sharpe ratio. The
next 30 days are traded with that choice. All the test windows joined together make the reported result.

"Never trade" is on the list on purpose. If nothing worked in training, the honest choice is to stay out. That happened
in 14 of the 43 windows.

## Clock changes

One day in March has 23 hours and one in November has 25, with 1 a.m. twice. The code builds the list of hours that
really happened from elapsed time, then numbers the two 1 a.m. rows. When averaging history, the two are combined first
so that day still counts once.

Forecast files go through the same list of hours. A file that covers the March day must have 143 hours per zone over its
six days, and one that covers the November day must have 145. The quality check counts the hours each file should have,
so a real 23 hour day passes and a missing hour does not.

## Risk numbers

- **Sharpe ratio**: average daily profit divided by its standard deviation, times the square root of 365, since power
  trades every day of the year.
- **Max drawdown**: the biggest fall from a high point in total profit. It starts from zero, so losing from day one
  counts.
- **95% shortfall**: the average loss on the worst 5% of days.
- **Hit rate**: the share of traded days that made money. It says nothing about the size of wins and losses.

## Rerunning only what changed

`targets` remembers a hash of every step's inputs and skips a step when they all match the last run. The first version
passed one big `cfg` object to every step, so changing the cost looked like a change to everything and all 48 months of
prices were read again.

Now each section of the config is its own small step (`signal_cfg`, `execution_cfg` and so on). After an edit all of
them are looked at again, which takes no real time, but only the edited one gets a new value. Steps that use the other
sections see the same input as before and are skipped.

The cost still reruns the backtest, not just the final table. The trading threshold is picked on training profit after
costs, so a new cost can pick a different threshold.

The list of zones is split from the rest of the data section. Reading a month depends on the zones but not on the date
range, so adding a month leaves the old ones alone. Forecasts are read month by month the same way.

`tests/testthat/test-pipeline.R` runs the real pipeline in a temporary folder on made-up prices. It changes February
and checks that January and March are not read again. It also raises the cost by $0.50 and checks that no price or signal
step runs, and that the always-sell baseline loses exactly $0.50 more per MWh.

## A bug worth knowing about

Two identical runs once gave slightly different profit. DuckDB adds numbers on several threads, and adding decimals like
0.1 in a different order changes the last digit. That was enough to push a signal sitting exactly on a $1 threshold to
the other side. The query now adds exact decimals, and a test shuffles the rows and expects the same signal bit for bit.
