with target as (
  select delivery_date, hour_local, occurrence, zone, dam, rt, load_mw, bid_deadline
  from prices
),
history as (
  -- average the repeated november hour so one day is one vote
  select
    delivery_date, hour_local, zone, available_at,
    -- exact decimals so row order and threads cannot change the last digit
    cast(avg(cast(dam - rt as decimal(12, 2))) as decimal(12, 4)) as dart,
    -- the forecast that days own bid had so it is always older than this bid
    cast(avg(cast(load_mw as decimal(12, 2))) as decimal(12, 4)) as load_mw
  from prices
  group by delivery_date, hour_local, zone, available_at
),
known as (
  select
    h.zone, h.hour_local, h.delivery_date, h.load_mw, t.delivery_date as target_date,
    -- the real guard only prices already published when bids are due
    case when h.available_at <= t.bid_deadline then h.dart end as dart
  from (select distinct delivery_date, hour_local, zone, bid_deadline from target) t
  join history h
    on h.zone = t.zone
    and h.hour_local = t.hour_local
    and h.delivery_date >= t.delivery_date - {lookback_days} - 1
    and h.delivery_date < t.delivery_date
),
past as (
  select
    target_date, hour_local, zone,
    -- d minus 2 is the newest day that can be known
    max(case when delivery_date = target_date - 2 then dart end) as dart_latest,
    max(case when delivery_date = target_date - {days_back} then dart end) as dart_last_week,
    case when count(dart) >= {min_days} then avg(dart) end as dart_mean,
    max(case when delivery_date = target_date - {days_back} then load_mw end) as load_last_week,
    case when count(load_mw) >= {min_days} then avg(load_mw) end as load_mean
  from known
  group by target_date, hour_local, zone
)
select
  t.delivery_date,
  t.hour_local,
  t.occurrence,
  t.zone,
  t.dam,
  t.rt,
  cast(p.dart_latest as double) as dart_latest,
  cast(p.dart_last_week as double) as dart_last_week,
  p.dart_mean,
  -- percent so big and small zones can share one model
  -- plain sign here since the model works out the direction itself
  cast(100 * (t.load_mw - p.load_last_week) / nullif(p.load_last_week, 0) as double) as load_change,
  cast(100 * (t.load_mw - p.load_mean) / nullif(p.load_mean, 0) as double) as load_vs_usual
from target t
left join past p
  on p.zone = t.zone
  and p.hour_local = t.hour_local
  and p.target_date = t.delivery_date
order by t.delivery_date, t.zone, t.hour_local, t.occurrence
