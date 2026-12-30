# How it works

To see the main steps joined together on 14 real days, start with the [worked example](WORKED_EXAMPLE.md). This page explains each step and the reasons for it.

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

Two tests check this, and both run on every signal in the registry. One changes every price from the day before delivery
onward, and every load forecast saved after the deadline, and expects the position to stay the same. The other changes the prices and forecasts that were known in time and expects the
signal to move. The second one matters because a signal that ignored all its inputs would pass the first.

Two more tests check the check. One deletes the `available_at` rule from the lagged DART query and confirms that the
signal then moves when late prices change. The other lets the forecast join look one day too far ahead and confirms that
the load signal moves when late forecasts change.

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

The load forecast change and ridge signals below use this joined forecast.

## The signals

A signal is a guess at tomorrow's DART in dollars, for one zone and hour. Positive means sell day-ahead, negative means
buy.

**Lagged DART** averages the last 28 known values. If 5 p.m. in WEST has been $3 cheaper in real time, the signal is +3
and the trade is to sell day-ahead.

**Same hour last week** copies one value from seven days before. Power use follows the working week, so a Wednesday may
look more like last Wednesday than like Monday. For 5 p.m. on 20 March 2024 in New York City it looks at 13 March, when
the day-ahead price was $23.93 and the real-time price was $18.06. The signal is 23.93 - 18.06 = +5.87.

If last week had no such hour, there is no signal and no trade. That happens at 2 a.m. a week after the March clock
change.

**Load forecast change** does not look at prices at all. It asks whether tomorrow needs more power than the same hour a
week ago. This is the real example for 5 p.m. on 20 March 2024 in New York City:

| Delivery day | Bid due | Newest forecast in time | Forecast load |
|---|---|---|---|
| 13 March | 12 March, 5 a.m. | file named for 12 March | 5,444 MW |
| 20 March | 19 March, 5 a.m. | file named for 19 March | 5,562 MW |

Load is up 118 MW, and 118 / 5,444 = 2.17%. The signal is -2.17, so the trade is to buy day-ahead.

Why buy? When demand is high, the power plants still available are expensive ones, so a small surprise can push the
real-time price up a lot. A buyer day-ahead gets paid that real-time price. This is a guess about direction, and it was
fixed before the signal was run. The opposite guess was not tried.

Three choices matter here:

- It compares with a week ago and not yesterday, because weekends usually need less power than weekdays.
- For 13 March it uses the forecast from 12 March, not a later and better one. Both forecasts are then about the same
  age, so the difference is a change in load and not a change in forecast quality.
- It is a percentage. 100 MW is small in New York City and large in WEST. So for this signal a threshold of 5 means 5%,
  not $5.

If either forecast is missing there is no trade.

**Ridge regression** combines several inputs into one guess. It has its own section below.

## Reading the load signal's result

The total is $392,697 with a Sharpe of 1.34, so the first thing to do is doubt it. I checked three things:

- **Is it a leak?** No bid used a forecast saved after its deadline. I also rebuilt the signal and the profit with
  separate code, and both matched.
- **Is it a few days?** Yes, mostly. 24 December 2022 alone made $130,665. Without the best 20 of 1,279 days, $6,477 is left.
- **Is it steady?** No. 2022 made $406,120, and 2023 and 2024 both lost money.

So the signal caught a few large price spikes, mostly in 2022. That may be a real effect, but a handful of events is too
few to be sure.

## Declaring signals first

If you try twenty signals and report the best one, it will look good by luck. So each signal is written down before it
is run:

- `R/signals.R` has the registry: a name, a function, its SQL file and the settings it needs.
- `config.yml` has one fixed value for each setting. A list of values is refused, because trying several would be tuning.
  The one exception is the list of lambdas for ridge, which is picked from inside each training window.

The run stops if a signal is in the registry but not the config, or the other way round. So a signal cannot be left out
of the results by accident, and the leakage tests pick up a new one without being edited.

Every signal returns the same columns and goes through the same walk-forward code on the same test windows. The only
things chosen from data are the trading threshold, the volatility cutoff and, for ridge, lambda and the weights. All are
described below. `trials.csv` keeps every signal, threshold and cutoff tried in each window, and `fits.csv` keeps every lambda. A filtered row with quantile 1 is "no filter", so it repeats the unfiltered
run and is not a new try.

## Walk-forward testing

One setting is left to choose for each unfiltered signal (ridge also has lambda, see the next section): how large it has to be before it is worth trading. Choosing it on all the data and then
reporting results on the same data would be cheating, so the code moves through time:

```
train 180 days | skip 2 | test 30 days
               train 180 days | skip 2 | test 30 days
```

In each training window it tries $0, $1, $2, $5 and "never trade", and keeps the one with the best Sharpe ratio. The
next 30 days are traded with that choice. All the test windows joined together make the reported result.

"Never trade" is on the list on purpose. If nothing worked in training, the honest choice is to stay out. That happened
in 14 of the 43 windows for lagged DART, 27 for same hour last week, 14 for load forecast change and 18 for ridge.

## Ridge regression

**The idea.** Each other signal looks at one thing. Ridge gives a weight to each of ten inputs, adds them up and predicts
the gap in dollars:

| Inputs | What they are |
|---|---|
| `dart_latest`, `dart_last_week`, `dart_mean` | the gap in this hour two days ago, seven days ago, and averaged over 28 days |
| `load_change`, `load_vs_usual` | percent change in the load forecast from last week, and from its 28 day average |
| `hour_sin`, `hour_cos`, `half_day_sin`, `half_day_cos` | the hour as a position on a circle, so 11 p.m. is next to midnight |
| `weekend` | 1 on Saturday and Sunday |

All zones share the same weights. If any input is missing there is no trade.

**Why shrink.** Ordinary regression picks the weights that fit the past best, and with noisy prices that means fitting
the noise. Ridge adds a penalty on large weights. Its strength is called lambda. This is the example in
`tests/testthat/test-ridge.R`:

- the input is 10, 10, 30, 30 and the gap is 1, 1, 5, 5
- the input has mean 20 and spread 10, so scaled it is -1, -1, 1, 1
- the gap has mean 3 and spread 2, so scaled it is also -1, -1, 1, 1
- they match perfectly, so ordinary regression gives weight 1. Ridge gives 1 / (1 + lambda)
- with lambda 1 the weight is 0.5, and the guess for an input of 30 is 3 + 2 * 0.5 * 1 = 4, not 5
- with lambda 3 the weight is 0.25 and the guess is 3.5

With a huge lambda every weight is near zero and the guess is just the average gap.

**Choosing lambda.** The 180 training days are split:

```
fit 118 days | skip 2 | validate 60 | skip 2 | test 30 days
```

The weights are fitted on the first part for lambda 0.01, 0.1, 1, 10 and 100. The lambda with the smallest error on the 60
validation days wins, and a tie goes to the larger one. The trading threshold and volatility cutoff are also picked on those
60 days. The model has already seen the answers for the 118 fit days, so its profit there would look too good.

**Scaling without a leak.** A percent and a dollar have different sizes, so each input has its mean subtracted and is
divided by its spread. Those two numbers come from the 118 fit days and are reused on later days. Using all the
data would tell the model how wild the future gets. A test makes every test-day input 50 times larger and checks that no
weight, lambda or validation forecast changes.

**The seed.** Nothing in this fit is random, because lambda is judged on fixed days and not on shuffled groups. The
seed is still set before each fit so that it stays repeatable if that changes.

**Checking that it can work.** One test builds a made-up gap from two inputs with weights 6 and -4 plus noise. Ridge finds
both to within 0.5 and trades better than either input alone. Another test uses pure noise and checks that ridge shrinks
to the average.

**What happened.** Ridge made $235,527 with a Sharpe of 0.71. That beats the 28 day average, which lost $44,045, but not
the load signal alone at $392,697.

- 23 and 24 December 2022 made $206,035 of it. Without its best 10 days it loses money.
- In 21 of 43 windows it chose lambda 100, so it found little worth using.
- The load inputs did most of the work. The past gaps had weights that changed sign about half the time.

I also rebuilt the ten inputs in plain R from the checked prices and joined forecasts, and solved the ridge formula directly
without glmnet. It chose the same
lambda in every window and gave the same total profit.

## The volatility filter

**Where the idea came from.** I saw that lagged DART lost $93,879 in December 2022 and then thought of this filter. That
matters. A rule invented after seeing a loss will usually look good on that loss. So the December 2022 improvement below
does not show that the filter works.

**What it measures.** For each zone and hour, take the DART values of the last 28 published days and compute their standard
deviation. That is the typical distance from the average, in dollars. With known gaps of 2, 4 and 9:

- the average is 5, so the distances are -3, -1 and 4
- squared they are 9, 1 and 16, which add to 26
- divide by one less than the number of days, 26 / 2 = 13, and the square root is $3.61

The window ends on D-2, like lagged DART, and the same leakage test checks it. With fewer than 14 known days
there is no value.

**Choosing the cutoff.** This uses the same training days as the threshold. The threshold is picked first and does not
change. Then four choices are tried: a cutoff that keeps the calmest 50%, 75% or 90% of the training hours, or no filter.
The best training Sharpe wins, and a tie means no filter. This is the small example in
`tests/testthat/test-volatility.R`, with one trade a day:

| Training day | Volatility | Profit | Cutoff 2 (50%) | Cutoff 3 (75%) | No filter |
|---|---|---|---|---|---|
| 1 | 1 | 1 | 1 | 1 | 1 |
| 2 | 2 | 2 | 2 | 2 | 2 |
| 3 | 3 | 1 | 0 | 1 | 1 |
| 4 | 10 | -21 | 0 | 0 | -21 |
| Average / standard deviation | | | 0.78 | 1.22 | -0.38 |

So the cutoff is $3. The test days have volatility 3, 3.01 and unknown. Only the first one trades. The dollar cutoff is
carried over and not the percentage: ranking the test days would need test days that have not happened yet.

A test changes every price, signal and volatility after the training days and checks that the cutoff stays the same.

**What happened.** The filter halved the lagged DART loss, from $44,045 to $20,745, and made the other three signals worse.

- In the window that starts on 24 December 2022 the chosen cutoff was $57.00. The storm days pushed most zones and hours
  above it, but only from 26 December, when prices from the 24th could be used. On 26 December the filtered signal lost $3,684
  and the unfiltered one $17,555.
- On 24 December the filter made things worse, a loss of $9,243 against $2,702, because it removed some trades that won.
- Outside December 2022 the filter cost lagged DART $23,267.
- The load signal makes its money on wild days, so avoiding them removed $47,365 of profit. For ridge it removed $188,086.

## Counting the tries

Flip 40 fair coins ten times each and one of them will probably show eight or more heads. That coin is not special. A
backtest works the same way: the best of 40 setups looks good partly because there were 40. Correcting for that (see [below](#correcting-for-the-tries)) needs the
true number of tries, including the bad ones, so the pipeline writes them down by itself.

**What counts as one try.** One signal with one full set of choices, run over all the test windows. Each signal has ten:

- five fixed thresholds: $0, $1, $2, $5 and never trade
- the threshold picked again in each training window
- that picked threshold with a cutoff that keeps 50%, 75% or 90% of training hours
- the picked threshold with the picked cutoff

That is 5 + 1 + 3 + 1 = 10, and 10 * 4 signals = 40. The cutoff that keeps 100% is not counted because it is the
unfiltered run again.

`trials.csv` is different. It has one row per choice in each training window and is replaced on every run. The log
has one row per setup over the whole study and is never replaced.

**A small example.** This is from `tests/testthat/test-triallog.R`, with one trade a day. The signal is 1 or 3, and the
profit after costs is what a trade that day would make:

| Day | Signal | Profit if traded | Threshold 0 | Threshold 2 |
|---|---|---|---|---|
| train 1 | 1 | -1 | -1 | 0 |
| train 2 | 3 | 2 | 2 | 2 |
| train 3 | 1 | -1 | -1 | 0 |
| train 4 | 3 | 1 | 1 | 1 |
| Training average / standard deviation | | | 0.17 | 0.78 |
| test 1 | 1 | 3 | 3 | 0 |
| test 2 | 3 | 1 | 1 | 1 |
| test 3 | 3 | -2 | -2 | -2 |
| Test total | | | 2 | -1 |

Training picks threshold 2, which then loses 1. Threshold 0 would have made 2. Both rows go in the log. Reporting the
2 would be cheating, because nobody could have known to pick it.

**The hash.** The signal, threshold, cutoff, settings and dates are joined into one text, and md5 turns that into a
short code. The same setup always gives the same code, and any change gives a different one. Settings are sorted first,
so moving lines around in `config.yml` does not look like a new try. The hash covers the setup and not the results, so it
would not reveal an edited profit.

**When a row is added:**

| What happened | Rows added |
|---|---|
| the same run again | 0 |
| a sixth threshold in the list | 6 per signal: itself, and the five that pick a threshold |
| a new setting for one signal | 10 |
| a new cost or a longer study | 40 |
| a fix that changes a result | 1 for each result that moved, under the old hash |

The number of tries is the number of different hashes, so a fix does not count as a new idea. A longer study does get new
hashes, so tries should be counted for one set of dates at a time.

The log is committed to git, because `output/` can be deleted and the count must survive that. A test lists the setups
`config.yml` asks for and fails if one is missing from the log. The small sample writes to `output/extract/` instead.

## Keeping the README true

The README has hundreds of numbers, and I used to copy them by hand. After a rerun it is easy to miss one. So the files behind it are
committed in `results/`, and `scripts/check_readme.R` works every number out again from them.

- **Tables.** Each results table has a hidden line above it, like `<!-- table: results -->`. The script builds the same table from the files and compares cell by
  cell. If the README says 1.43 for the load signal and the file has 1.33518, it rounds to 1.34 and prints
  `table results, Load forecast change, Sharpe: readme says 1.43 and the files say 1.34`.
- **Sentences.** `R/readme_facts.R` has each sentence with a gap where the number goes. The gap is filled from the files and the
  result has to be in the README word for word.
  There is one function per part of the results, such as `ridge_facts` or `cost_facts`, in the order of the README. The lookups they share, like the profit of a
  strategy over some days, are in `R/readme_lookups.R` and are tested on five made-up days that can be added up by hand.
- **Leftovers.** Everything that was checked is taken out of the Results section. If a number is still there, nothing checked it and
  the script fails. Dates and settings, like the 14 day block, are on a short list of exceptions.
- **Claims without a number.** "Only the load signal has intervals above zero" is tested as a yes or no.

**Why whole numbers matter.** The text -1.34 contains 1.34, so a plain search would accept the wrong sign. The script does not
accept a match that touches another digit, a minus or a percent sign.

**It found a mistake on the first run.** The README said the load signal bought at an average of $191 on 24 December 2022 and that real-time prices
averaged $752. Those were the averages over all 264 zone-hours. The signal bought in only 236 of them, and there the
averages are $195 and $749. The profit was right, only the sentence was wrong.

**What it cannot tell you.** It shows that the README and the files agree. If the backtest had a bug, both would be wrong together.
The script does check that the daily profits, the zone totals, the summary and the trial log have the same totals, so files from two
different runs do not pass.

**The rest of the README.** The "What I learned" section repeats some numbers, so the same check runs on it. `tests/testthat/test-readme-layout.R` checks things that are not
numbers:

- Every file in `R/` is in the diagram exactly once, and the groups are the modules from `docs/DESIGN.md`. If I add a file and forget the diagram, the test fails.
- Every results table and every file in `results/` is in the list of commands, so a reader can always find out how to make a number again.
- Every link to a file or a heading in this repo works. A link to `#40-setups-were-tried` needs a heading that says "40 setups were tried", so renaming the
  heading breaks the test. Links to other websites are not tested, because a site that is down would fail the build.

**The worked example.** `scripts/worked_example.R` prints the tables of `docs/WORKED_EXAMPLE.md`, and `tests/testthat/test-worked-example.R` compares them with the page. The test also
reads every sum on the page, works it out, and checks that its inputs are in a table, in the config or in an earlier sum. So a reader never needs a number that is not there.

## What version 1.0.0 means

A version is a name for one exact state of the project. If someone writes "the load signal lost $2,976 in 2025, version 1.0.0", another person can open that
version and find the same number, even if the project has changed since.

- **The date** in `CHANGELOG.md` is the day of the release. A test checks that it is a real date, not in the future, and not before the holdout was opened, since the release reports
  that result.
- **The release notes** repeat the main numbers in plain sentences. `tests/testthat/test-release.R` works each one out from `results/`, the same way as for the README. If a number changes
  and the notes do not, the test fails.
- **The clean clone.** My own folder has files that git does not track, like downloaded prices and installed packages. The project could work here and fail for everyone else. So I
  cloned it into an empty folder and ran the README from the top. That found two gaps: the README never said to clone, and duckdb does not compile with the conda R on my Mac.
- **CI does the same on every push.** It starts from a fresh copy on Linux. A test compares the commands in the README with the ones CI runs, so the two cannot drift apart.

1.0.0 does not mean that the strategy works. It means that the study is finished and its answer can be checked.

## How sure are the numbers

The load signal has a Sharpe of 1.34 over 1,279 days. With other days it would have been different, but how different? There
is only one history, so the bootstrap builds other possible ones out of it. It draws days at random, some twice and some
not at all, until there are 1,279 again, and works out the Sharpe. After 10,000 rounds it cuts off the lowest 2.5% and the
highest 2.5%. What is left is the 95% interval.

**A case small enough to list.** Two days, with profits of $1 and $3 on 1 MWh each:

| Draw | Net per MWh |
|---|---|
| 1, 1 | $1 |
| 1, 3 | $2 |
| 3, 1 | $2 |
| 3, 3 | $3 |

Each draw is equally likely. The 95% interval is $1 to $3. A 40% interval is only $2, because half of the draws give $2.
Both are in `tests/testthat/test-bootstrap.R`.

**Why blocks.** Drawing single days acts as if each day has nothing to do with the one before. Storms last several days, and
neighbouring days can share a threshold. So whole blocks of 14 days are drawn, which keeps a storm in one piece and
covers two full weeks. A block that runs past the last day carries on from the first. With five days and blocks of
three that start on days 4 and 2:

```
4 5 1 | 2 3 4   the last 4 is cut off, which leaves 4 5 1 2 3
```

A test shows why it matters. The profit is ten days of +1, then ten days of -1, over and over. Blocks of ten give an interval
about 1.8 times as wide as single days, because there are really 20 runs and not 200 separate bets.

**A case where nothing can move.** If the block is as long as the study, every draw is the same days started from another
place. So both ends must equal the plain number. With profits of 4, 0 and 2 the mean is 2 and the standard deviation is
2, so both ends of the Sharpe interval are 1 times the square root of 365. This checks the days, both formulas and the
differences in one go.

**Comparing with a baseline.** The signal and the baseline are scored on the same drawn days, and the difference is taken inside
each round. Say the random baseline always makes $1 less than the signal on the same day. Then the difference is $1 in
every round and there is no doubt, even if both go up and down a lot. Checking whether two separate intervals overlap would miss that.

**When there is no answer.** If a strategy traded so rarely that some draws have no trades, those draws have no profit per MWh.
The interval is then left empty. Skipping those draws would keep only the ones where it traded. This happens in the
small sample but not in the full study.

**What happened.** The load signal's Sharpe interval is 0.73 to 2.28, and against always selling it is ahead by 0.25 to 3.23. Every
other signal has an interval for its own Sharpe that includes zero.

**What it cannot tell you.** It can only shuffle days that happened. One single day made a third of the load signal's profit, and about 37% of
the draws leave that day out while others have it two or three times. That is why the interval is wide. But most draws
are still 20% to 38% days from 2022, because 365 of the 1,279 days are. Using only 2023 and 2024 the interval is -1.79 to 0.73. It
also knows nothing about the other 39 setups that were tried. The next section deals with those.

## Correcting for the tries

This takes two steps. The first asks how sure we are that one Sharpe is above zero. The second raises the zero to what luck
would give the best of all the tries. All Sharpes in the formulas are per day, so without the square root of 365.

**Step 1, the probabilistic Sharpe ratio.** Two facts about the shape of the daily profits matter:

- **Skew** says which side the extreme days are on. Big rare losses make it negative, big rare wins positive.
- **Kurtosis** says how extreme they are. A normal curve has 3.

Take four days with profits of 0, 0, 0 and 4. This is the example in `tests/testthat/test-overfit.R`:

- the mean is 1 and the standard deviation is 2, so the daily Sharpe is 0.5
- the distances from the mean are -1, -1, -1 and 3
- their squares average 12 / 4 = 3, their cubes 24 / 4 = 6 and their fourth powers 84 / 4 = 21
- skew is 6 / 3^1.5 = 1.155, and kurtosis is 21 / 3^2 = 2.333
- noise = 1 - skew * Sharpe + (kurtosis - 1) / 4 * Sharpe^2 = 1 - 0.577 + 0.083 = 0.506
- z = (0.5 - 0) * sqrt(4 - 1) / sqrt(0.506) = 1.217

A normal table turns 1.217 into 0.888. That is the chance that the true Sharpe is above zero. The usual bar is 0.95, so
four days are not enough.

**Step 2, the deflated Sharpe ratio.** Say this was the better of two tries, with daily Sharpes of 0.5 and 0.1. How good would the
best be if neither had any skill? The formula needs the number of tries N and the spread of their Sharpes:

```
lucky Sharpe = spread * (0.4228 * z(1 - 1/N) + 0.5772 * z(1 - 1/(N * 2.718)))
```

Here z(p) is the point on a normal curve with a share p below it. The two weights are 1 minus Euler's constant and Euler's
constant, which come from the maths of the largest of many random draws.

- the spread of 0.5 and 0.1 is 0.4 / sqrt(2) = 0.283
- z(1 - 1/2) = 0 and z(0.816) = 0.900
- the lucky Sharpe is 0.283 * 0.5772 * 0.900 = 0.147
- z = (0.5 - 0.147) * sqrt(3) / sqrt(0.506) = 0.860, which the table turns into 0.805

So one extra try took the answer from 0.888 to 0.805. A second test repeats the worked example of the paper this comes from
(Bailey and Lopez de Prado, 2014, "The Deflated Sharpe Ratio") and gets the same 0.9004.

**Does it catch luck?** One test makes 100 strategies out of pure noise, 500 days each, and keeps the best. It does that 30 times.
Step 1 calls all 30 winners significant. Step 2 calls none of them significant. Another test gives one of 100 noisy strategies a
real edge and checks that step 2 still finds it. Without that, a formula that always said no would pass.

**What happened.** The trial log has 40 setups, and the spread of their yearly Sharpes is 0.79. The lucky Sharpe is 1.72 a year. The best
real one is the load signal with 1.34, so it does not even reach what luck would be expected to give. Its deflated value is 0.07.

**Why step 1 said more than 0.999.** The skew of the load signal is 21.6, because one storm day made a third of the profit. In
the noise formula positive skew is subtracted, so noise falls to 0.24 where a normal curve would give about 1. The formula
treats a lucky day as good news. With so few big days, skew and kurtosis are rough guesses, so I would not lean on that number.

**What it cannot tell you.**

- It assumes independent tries. The 40 are four ideas with ten versions each. That makes the true number of tries smaller,
  but the four ideas being different makes the spread larger. With the spread that noise alone gives one Sharpe (0.53) and still 40
  tries, the load signal would get 0.73. That is also under 0.95.
- It assumes each day is independent. The load signal's profit has a correlation of 0.24 with the day before.
- It can only count what is in the log.

## Does the winner stay a winner

The deflated Sharpe ratio asks if the best number is too good to be luck. This check asks something simpler. If I pick the best
setup on some of the days, is it still good on the others? The share of times it is not is called the probability of backtest
overfitting, or PBO. The method is combinatorially symmetric cross-validation (Bailey, Borwein, Lopez de Prado and Zhu, 2017):

1. Cut the test days into an even number of blocks.
2. Take half of the blocks and find the setup with the best Sharpe there.
3. Rank that setup on the blocks that were left out.
4. Repeat for every way to choose half of the blocks. PBO is the share of splits where the winner is at or below the median.

**A case small enough to count.** Three setups and four blocks of one day each:

| Setup | Block 1 | Block 2 | Block 3 | Block 4 |
|---|---|---|---|---|
| steady | 3 | 1 | 2 | 4 |
| early | 5 | 4 | -1 | -2 |
| late | -3 | -1 | 5 | 6 |

There are six ways to take two blocks out of four. For two days with profits a and b, the Sharpe is (a + b) / |a - b| times a number
that is the same for everyone, so that is enough for ranking:

| Setup | 1, 2 | 1, 3 | 1, 4 | 2, 3 | 2, 4 | 3, 4 |
|---|---|---|---|---|---|---|
| steady | 2 | **5** | **7** | **3** | **1.67** | 3 |
| early | **9** | 0.67 | 0.43 | 0.60 | 0.33 | -3 |
| late | -2 | 0.25 | 0.33 | 0.67 | 0.71 | **11** |

The winner of each column is in bold. Now look at the blocks that were left out, which is the column mirrored from the other end:

- picked on 1, 2: early wins. On 3, 4 it has -3, the worst of three. Miss.
- picked on 1, 3 or 1, 4 or 2, 3 or 2, 4: steady wins. In the mirrored column it is the best again. Four hits.
- picked on 3, 4: late wins. On 1, 2 it has -2, the worst of three. Miss.

Two misses out of six, so PBO is 0.33. `tests/testthat/test-cscv.R` checks each of these numbers.

**Why this way of splitting.** Both halves are about the same length, so their Sharpes can be compared, and each half is used once to pick
and once to check. Blocks keep neighbouring days together, so a storm is mostly on one side and not on both.

**What noise gives.** If no setup has skill, being first in one half says nothing about the other, so the winner is below the median half
of the time. A test makes 200 studies of pure noise with 20 setups each, and the average PBO is 0.497. One study alone is a rough
guess: those 200 run from 0.07 to 1.00. Two more tests check the ends. A setup with a real edge gives almost 0, and setups that
are good in one half of the study and bad in the other give 1.

**What happened.** With 16 blocks of about 80 days there are 12,870 splits. The winner misses in 3,626 of them, so PBO is 0.28. That is
better than noise on average, but 15% of the noise studies were this low too.

**Where the misses come from.** The load signal earned nearly all its money in 2022, and five of the blocks are mostly 2022:

| 2022 blocks in the picking half | Splits | Misses |
|---|---|---|
| 0 | 165 | 95% |
| 1 | 1,650 | 55% |
| 2 | 4,620 | 25% |
| 3 | 4,620 | 16% |
| 4 | 1,650 | 33% |
| 5 | 165 | 71% |

With no 2022 in the picking half, some other setup usually wins and then does badly in 2022. With all of it there, the load signal wins and
has little left for the other half. It looks good when 2022 is on both sides. The same year cannot be split like that in real
trading, so 0.28 is a kind number.

**What it cannot tell you.**

- It compares setups with each other and not with zero. A winner can beat the median and lose money. The winner lost money in
  29% of the splits, which is the `winner_loses` column.
- It mixes past and future. That is fine for asking if a ranking is stable, but it is not how anyone trades.
- The splits share the same days, so 12,870 of them is not 12,870 pieces of evidence.
- The 40 setups are four ideas with ten versions each, so close copies often rank next to each other.

## What if the cost is wrong

The cost is $0.3833 per MWh, and $0.25 of it is my guess for slippage. So the same trades are scored again at other costs.

**Break-even by hand.** This is the example in `tests/testthat/test-costs.R`, with five hours over two days:

| Hour | Position | Day-ahead | Real-time | Profit before cost |
|---|---|---|---|---|
| day 1, a | sell | $40 | $30 | $10 |
| day 1, b | sell | $40 | $55 | -$15 |
| day 1, c | buy | $25 | $35 | $10 |
| day 1, d | none | $30 | $30 | $0 |
| day 2, a | sell | $50 | $49 | $1 |

- profit before cost is 10 - 15 + 10 + 0 + 1 = $6
- four hours were traded with 1 MW each, so 4 MWh
- net profit at cost c is 6 - 4 * c
- that is zero at c = 6 / 4 = $1.50

At $1.49 there are 4 cents left and at $1.51 it is 4 cents short. The test charges these costs in the normal scoring code and
gets the same.

**Why no search is needed.** Every MWh pays the same cost, so net profit is a straight line in the cost. If the trades were scored at
cost c0, then:

```
break-even = c0 + net profit / MWh traded
```

For the load signal that is 0.3833 + 392,697 / 159,235 = $2.85. Taking off the $0.1333 fee leaves $2.72 for slippage.

**Reading the figure.** It shows the Sharpe ratio, not the profit. The Sharpe is zero when the average profit is zero, so each line crosses
zero exactly at its break-even. The lines are not quite straight. A cost takes more from days with many trades than from
days with few, so it also changes how much daily profit swings.

**A negative break-even.** Same hour last week has -$0.62. It loses money for free, so someone would have to pay it $0.62 per MWh. A strategy
that never trades has no break-even, and the cell is left empty.

**What happened.** The load signal and ridge can bear far more than $0.25 of slippage, so the guess does not decide if they made money.
But the load signal's break-even is $5.86 in 2022 and -$0.03 over 2023 and 2024. One number for the whole study hides that.

**What it cannot tell you.**

- The trades do not change with the cost. In real life a higher cost would make training pick wider thresholds or no trading.
- Every hour gets the same cost. On a storm day slippage could be much larger, and those days made most of the money.
- A high break-even is not proof of skill. It is worked out from the same lucky days as the profit.

## Where the profit comes from

One total can hide a lot. So the same hourly profits are added up in two other ways: by zone and hour, and by day with the biggest days taken out.

**By zone and hour.** This is the example in `tests/testthat/test-exposure.R`, with a cost of $0.50 per MWh:

| Day | Zone | Hour | Position | Day-ahead | Real-time | Net profit |
|---|---|---|---|---|---|---|
| 1 | NORTH | 0 | sell | $40 | $30 | $9.50 |
| 1 | WEST | 0 | sell | $40 | $55 | -$15.50 |
| 1 | NORTH | 1 | buy | $25 | $35 | $9.50 |
| 1 | WEST | 1 | none | -$30 | -$30 | $0 |
| 2 | NORTH | 0 | sell | $50 | $49 | $0.50 |
| 2 | WEST | 0 | none | $20 | $20 | $0 |
| 2 | NORTH | 1 | buy | $30 | $33 | $2.50 |
| 2 | WEST | 1 | buy | $10 | $14 | $3.50 |

Adding over days gives the four squares of a small heatmap:

| Zone | Hour 0 | Hour 1 | Total |
|---|---|---|---|
| NORTH | $10.00 | $12.00 | $22.00 |
| WEST | -$15.50 | $3.50 | -$12.00 |
| Total | -$5.50 | $15.50 | $10.00 |

By day the same rows give $3.50 and $6.50, which is also $10. Every hour lands in exactly one square and one day, so the totals must match. If
they do not, rows were lost or counted twice. The tests check this on the real sample prices and on the files the pipeline writes.

**Turnover.** A stock can be held for months, so its turnover says how often it is replaced. A virtual trade is always closed at the
real-time price of its own hour, so everything is replaced every day. What is left to measure is how much was traded. Here it is 6 MWh over 2 days, or 3 a
day. There were 8 chances to trade 1 MW, so the share of the limit is 6 / 8 = 75%.

**Dropping days.** Take five days with profits of 5, -3, 10, 1 and -8. The total is 5.

| Dropped | Without 1 day | Without 2 days |
|---|---|---|
| best | 5 - 10 = -5 | -5 - 5 = -10 |
| worst | 5 + 8 = 13 | 13 + 3 = 16 |
| both ends | 5 - 10 + 8 = 3 | 1 |

One good day is the whole difference between winning and losing here. Dropping both ends is the fairer test, since it takes away luck of both kinds.

**What happened.** The load signal made $392,697, and $84,785 without its best ten days. Without the ten best and ten worst it made $166,874. Half of its
profit came from the morning and evening hours when demand climbs or peaks (6 to 8 and 17 to 19).

**What it cannot tell you.**

- The heatmap looks like 264 results, but neighbouring squares share the same days and weather. One storm colors a whole block.
- The good squares are known only afterwards. Trading just those would be choosing on the test days.
- The best and worst days are also known only afterwards. This shows how fragile a total is. It is not a better estimate of it.

## Reading the tear sheet

`docs/tearsheet.html` puts the study on one page. The question to ask about every number on it is: was this day used to choose anything?

**Marking the periods.** Take eight days, with three training days, one skipped day and two test days per window. This is the example in
`tests/testthat/test-tearsheet.R`:

| June | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Window 1 | train | train | train | skip | test | test | | |
| Window 2 | | | train | train | train | skip | test | test |

5 June is a test day in window 1 and a training day in window 2. That is allowed, because window 2 only trades later days. But it means the
calendar cannot be split into one training part and one test part. So the page marks two things:

- the bars show the training and test days of every window
- the grey area in the equity and drawdown figures is 1 to 4 June here. Those days were never tested, so no line is drawn there

**Drawdown.** Profits of 5, -3, -4 and 6 give totals of 5, 2, -2 and 4. The highest total so far is always 5, so the drawdown is 0, 3, 7 and 1.
The figure draws it below zero, and the lowest point, 7, is the max drawdown in the table.

**The trial table.** Each setup has its training Sharpe next to its test Sharpe. The setups that failed are there too. If you only saw the best row,
you could not tell skill from the best of 40 tries.

**The last panel** is the forward ledger: the first delivery day, how many days were written or missed, how many rows are scored or pending, and the profit of the scored ones.
It says so when there are no rows yet.

**What it cannot tell you.** The page shows the same files as the README, so it is not a second check of the backtest. The sample version covers
15 test days and says so at the top.

**The picture in the README.** `scripts/screenshot.R` opens the page in Chrome without a window, twice. The first time it asks how far down the
Drawdown heading is. The second time it saves a picture of exactly that height, so no figure is cut in half. The test page in
`tests/testthat/test-screenshot.R` has a block of 300 pixels, a heading of 40 and a block of 1200.6. The next heading starts at 1540.6, so the
picture must be 1540 pixels high.

A picture can go out of date without anyone noticing, because no test can read the numbers in it. So the script also saves a checksum of the page it
opened, which is a short code that changes when the file changes. If the page is replaced and the picture is not, the codes differ and a test fails.

## The 2025 holdout

Walk-forward testing keeps each threshold honest, but I still saw every result on 2021 to 2024 while I was building. I added a filter after seeing a bad month, for
example. The only fix is a stretch of days that nobody looked at until every choice was made. Here that is 2025.

**Freezing.** All settings are in `config.yml`. The last commit before the run has the tag `holdout-freeze`, so anyone can see the exact files. The plan for reading the
result was in that commit too: one named signal, and it has to make money with a Sharpe interval above zero.

**Unlocking.** `scripts/unlock_holdout.R` checks that the current commit is the tagged one and that no file was changed. Then it writes one line with the time, the
commit and a hash of the settings. To make the hash, every setting is written as a line of text and the lines are put in a fixed order:

| Settings | Text that gets hashed | Hash starts with |
|---|---|---|
| a is 1, b is 2 | `a=1`, `b=2` | `55c420c0` |
| the same, written in another order | the same text | `55c420c0` |

Changing the slippage from $0.25 to $0 gives a different hash, so a second try is refused:

```
refused: the holdout was opened on 2026-12-30T12:18:23Z with settings be9a43bf3268 and these are 32b412172f0c
```

That is the real message from trying it. With the same settings the script does nothing and the first time stays.

**Which days are scored.** Test windows start every 30 days from 2 July 2021. Window 43 starts 42 times 30 days later, on 13 December 2024, and ends on 11 January 2025.
Its December days were already in the backtest, so only the days from 1 January count. There are 13 windows in all, and the last one ends on 31 December 2025.

**Checking the code without looking at the answer.** The run is new code, and a bug found after opening the holdout is awkward. So I ran it on 2024 first,
where the backtest already gives the answer. All 3,032 strategy days that both cover had the same profit. The December 2024 days of the real run are compared in the same way.

**It still went wrong once.** Two of the 2025 forecast files have five days in them and not six, and my quality check stopped the run. I had to change code after the unlock.
I did it before any signal had been calculated, and no bid uses a forecast from more than two days ahead. That is a fair fix, but it belongs in the
README because the reader cannot see what I knew at that moment.

**Reading the result.** The load signal went from a Sharpe of 1.34 to -0.08, so it failed. The filtered ridge had 2.06 in the same year. It is tempting to call that the winner.
But with eight rows, one of them often looks good by luck, and I would never have named that one beforehand. Its interval includes zero as well.

**What it cannot tell you.** The interval on one year runs from about -2.5 to 2.75, so the holdout does not prove that the signal has no value. And it only works once.
If I changed a setting now and tried 2025 again, it would be one more backtest.

## The forward ledger

Every test above uses days that already happened, so I could always go back and change something. The ledger removes that option. Between midnight and
5 a.m. it writes down what each strategy will do tomorrow, before the day-ahead price of tomorrow exists.

**Tomorrow as a test day.** Take the night of 30 December 2026. The next delivery day is the 31st and its bids close at 5 a.m. on the 30th.

- The newest full day of real-time prices is the 29th. Prices of the 30th are dropped, also the ones already posted.
- Test windows still start every 30 days counted from 2 July 2021. The 67th one starts on 3 December 2026, so the thresholds come from 4 June to 30 November.
- The signal, threshold and filter code is the same as in the backtest. The test in `tests/testthat/test-forward.R` cuts the March 2024 sample two days before a
  delivery day and expects the same positions the full backtest gives for that day.

**The chain.** A hash is a short code made from a text. Change one letter of the text and the code is completely different. Each row's hash is made from
its own cells and the hash of the row before it:

| Row | Positions | Previous hash | Hash of this row |
|---|---|---|---|
| 1 | `S.B` | `0000...` | `bf6f...` |
| 2 | `...` | `bf6f...` | `4b5f...` |

These are the first four letters from the test in `tests/testthat/test-ledger.R`, which I also worked out in Python.

| What someone does | What gives it away |
|---|---|
| changes row 1 to `SSB` | the cells no longer make `bf6f...` |
| changes row 1 and its hash | row 2 still says `bf6f...` |
| deletes row 1 | row 2 points to a row that is not there |
| deletes row 2, the last one | the tip file says there were two rows ending in `4b5f...` |
| adds an old day at the end and redoes all hashes | its time is before the row above it, or too late for its delivery day |

**Running it twice.** The script first looks for tomorrow in the ledger. If it is there, it stops without downloading anything. The first version stays,
even if a second run would give other positions.

**What it cannot tell you.** Someone who rewrites every row, every hash and the tip file gets a clean check. So does someone who sets the computer's clock back
and has written nothing in between. A file cannot prove its own age. That takes a copy somewhere else, which is why the rows have to be pushed before the
deadline. Days that were skipped are allowed, but the check prints how many there are.

### Scoring a row

A row says what was traded but not what it earned. That is only known a day later. Say the row for WEST on 31 December 2026 starts with `S.B` and has no other
trades. These prices are made up for the test in `tests/testthat/test-scores.R`:

| Hour | Letter | Day-ahead | Real-time | Profit before cost |
|---|---|---|---|---|
| 0 | `S` | $40 | $30 | 40 - 30 = $10 |
| 1 | `.` | $30 | $50 | no trade |
| 2 | `B` | $20 | $35 | 35 - 20 = $15 |

That is $25 on 2 MWh. The cost is 2 times $0.3833, so the score is $24.2334.

**When a row is pending.** The script looks at every row without a score and asks two things. Is the delivery day over in New York? Does the zone have both prices
for all of its hours? If either answer is no, the row is left for the next night. Pending rows have no profit, which is not the same as a profit of zero.

**Why there is a second file.** Writing the score into the ledger row would change a row that is already hashed. So the score goes in `forward_ledger_scores.csv` with
the number and hash of its row. The test compares checksums of the ledger before and after scoring and they must be the same.

**Scored once.** A second run skips rows that have a score, even if a price was corrected in between. If scores could be redone, I could pick the version I like.
The scores file itself can still be edited by hand. The check catches an edit that no longer adds up, but not one made carefully. Anyone can catch that by working out the
profit again from the letters and the public prices.

**What to expect from it.** This is the only part of the project where nobody could have seen the answer first. It is also slow. The backtest has 1,279 days and still cannot tell
the best signal from luck, so a few weeks of ledger will not settle anything.

## Which days have to be there

The quality check compares the hours in the files with a list of hours that should exist. At first that list ran from the first to the last day found in the files.
A missing day in the middle was caught, but a missing last day made the list one day shorter too, so nothing looked wrong.

A small example: the config asks for March 2024 and the price files stop on the 30th. The old list had 30 days and all of them were there. The new list comes
from the config and has 31 days, so with two zones the check reports 2 x 24 = 48 missing zone-hours and the run stops.

This can happen when a monthly file is saved before the month is over, because a saved file is not downloaded again. If the run stops for this reason, delete that month's zip in
`data/raw` and run it again.

The nightly ledger job checks its prices the same way. It does not insist on the newest forecast file, because when a file is late the bid uses the one before it.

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

Now each section of the config is its own small step (`signals_cfg`, `execution_cfg` and so on). After an edit all of
them are looked at again, which takes no real time, but only the edited one gets a new value. Steps that use the other
sections see the same input as before and are skipped.

Each signal is its own branch, so changing the settings of one does not rebuild or retest the others. A new forecast file
only reruns the two signals that use forecasts.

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
