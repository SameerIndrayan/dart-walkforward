# plus means virtual supply (sell day ahead buy real time) and minus means virtual load
signal_to_position <- function(signal, threshold, position_mw = 1) {
  position <- sign(signal) * position_mw
  # inside the dead band the edge is too small to pay for
  position[abs(signal) <= threshold] <- 0
  # no history means no trade
  position[is.na(signal)] <- 0
  position
}

hourly_pnl <- function(position_mw, dam, rt, cost_per_mwh) {
  gross <- position_mw * (dam - rt)
  # cost is paid on every cleared mwh whichever side it was
  gross - abs(position_mw) * cost_per_mwh
}

daily_pnl <- function(table, position_mw, cost_per_mwh) {
  hourly <- data.table::data.table(
    delivery_date = table$delivery_date,
    pnl = hourly_pnl(position_mw, table$dam, table$rt, cost_per_mwh),
    mwh = abs(position_mw)
  )
  # flat days stay in as zeros so sharpe isnt flattered
  hourly[, .(pnl = sum(pnl), mwh = sum(mwh)), keyby = delivery_date]
}
