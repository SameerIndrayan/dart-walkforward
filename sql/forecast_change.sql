with target as (
  select delivery_date, hour_local, occurrence, zone, dam, rt, load_mw
  from prices
),
history as (
  -- average the repeated november hour so both 1 am rows a week later see one number
  select
    delivery_date, hour_local, zone,
    -- this load is the forecast that days own bid had so it is always older than this bid
    cast(avg(cast(load_mw as decimal(12, 2))) as decimal(12, 4)) as load_mw
  from prices
  group by delivery_date, hour_local, zone
)
select
  t.delivery_date,
  t.hour_local,
  t.occurrence,
  t.zone,
  t.dam,
  t.rt,
  -- percent so a big zone and a small one can share a threshold
  -- old minus new since more load than last week should lift real time and that means buy
  -- a missing forecast on either side gives null and the trader stays flat
  cast(100 * (h.load_mw - t.load_mw) / nullif(h.load_mw, 0) as double) as signal
from target t
left join history h
  on h.zone = t.zone
  and h.hour_local = t.hour_local
  -- one exact day and never the nearest one
  and h.delivery_date = t.delivery_date - {days_back}
order by t.delivery_date, t.zone, t.hour_local, t.occurrence
