always_sell_position <- function(table, position_mw) rep(position_mw, nrow(table))

random_position <- function(table, position_mw, seed) {
  # fixed seed so the baseline is the same coin flips every run
  set.seed(seed)
  sample(c(-1, 1), nrow(table), replace = TRUE) * position_mw
}
