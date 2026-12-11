# Shared rules for data preparation, modelling and evaluation.
# Kept in one file so the tests in tests/testthat can check them directly.

# ---- Capping rules -------------------------------------------------------

EXPOSURE_CAP   <- 1        # years
CLAIM_NB_CAP   <- 4        # claims per policy
LARGE_LOSS_CAP <- 100000   # per claim, in the data's currency (EUR)

cap_exposure  <- function(x, cap = EXPOSURE_CAP)   pmin(x, cap)
cap_claim_nb  <- function(x, cap = CLAIM_NB_CAP)   pmin(x, cap)
cap_claim_amt <- function(x, cap = LARGE_LOSS_CAP) pmin(x, cap)

# ---- Banding rules -------------------------------------------------------
# Each band function takes a numeric vector and returns a factor.
# Breaks are right-closed: (lower, upper].

band_with <- function(x, breaks, labels) {
  stopifnot(length(labels) == length(breaks) - 1)
  out <- cut(x, breaks = breaks, labels = labels, right = TRUE)
  if (anyNA(out[!is.na(x)])) stop("Value outside banding range")
  out
}

band_driv_age <- function(x) band_with(
  x, c(-Inf, 20, 25, 30, 40, 50, 60, 70, Inf),
  c("18-20", "21-25", "26-30", "31-40", "41-50", "51-60", "61-70", "71+"))

band_veh_age <- function(x) band_with(
  x, c(-Inf, 0, 2, 5, 10, 15, 20, Inf),
  c("0", "1-2", "3-5", "6-10", "11-15", "16-20", "21+"))

band_bonus_malus <- function(x) band_with(
  x, c(-Inf, 50, 60, 70, 80, 90, 100, Inf),
  c("50", "51-60", "61-70", "71-80", "81-90", "91-100", "101+"))

band_density <- function(x) band_with(
  x, c(-Inf, 50, 200, 500, 1000, 2500, 5000, Inf),
  c("1-50", "51-200", "201-500", "501-1000", "1001-2500", "2501-5000", "5001+"))

band_veh_power <- function(x) {
  x <- pmin(x, 12)
  factor(ifelse(x >= 12, "12+", as.character(x)),
         levels = c(as.character(4:11), "12+"))
}

# Set the base (reference) level of a factor to the level with the most exposure.
relevel_by_exposure <- function(f, exposure) {
  w <- tapply(exposure, f, sum)
  stats::relevel(f, ref = names(which.max(w)))
}

# ---- Risk premium --------------------------------------------------------
# Expected annual cost per policy = frequency (claims per year) x severity.
# `exposure` scales it to the period on risk.

risk_premium <- function(freq_rate, severity, exposure = 1) {
  stopifnot(all(freq_rate >= 0), all(severity >= 0), all(exposure >= 0))
  freq_rate * severity * exposure
}

# ---- Evaluation metrics --------------------------------------------------

# Total Poisson deviance. y = observed counts, mu = predicted counts (rate x exposure).
poisson_deviance <- function(y, mu) {
  stopifnot(length(y) == length(mu), all(mu > 0))
  2 * sum(ifelse(y > 0, y * log(y / mu), 0) - (y - mu))
}

# Gini from an exposure-weighted Lorenz curve.
# Policies are sorted from lowest to highest predicted rate; x = cumulative share of
# exposure, y = cumulative share of actual claims. Gini = 1 - 2 x area under the curve.
# 0 = no ranking power; higher is better. Ties are broken randomly with a fixed seed.
gini_exposure <- function(actual, pred_rate, exposure, seed = 1) {
  # A constant prediction has no ranking power by definition.
  if (length(unique(signif(pred_rate, 10))) == 1) return(0)
  set.seed(seed)
  # Round first so floating-point noise (e.g. a constant rate recovered as count/exposure)
  # does not create a spurious ordering.
  o <- order(signif(pred_rate, 10), runif(length(pred_rate)))
  x <- c(0, cumsum(exposure[o]) / sum(exposure))
  y <- c(0, cumsum(actual[o]) / sum(actual))
  auc <- sum(diff(x) * (head(y, -1) + tail(y, -1)) / 2)
  1 - 2 * auc
}

# Exposure-weighted bands of equal exposure (deciles by default) on a predicted value.
exposure_bands <- function(pred, exposure, n = 10) {
  o <- order(pred)
  cum <- numeric(length(pred))
  cum[o] <- cumsum(exposure[o]) / sum(exposure)
  pmin(ceiling(cum * n), n)
}

# Order factor levels naturally ("18-20" before "21-25", "101+" last) for display.
natural_order <- function(lv) {
  num <- suppressWarnings(as.numeric(sub("^[^0-9]*([0-9]+).*", "\\1", lv)))
  if (all(!is.na(num))) lv[order(num)] else sort(lv)
}

# Coarser driver-age banding for severity: separates only the youngest and oldest
# drivers. Compared with the 8-band version by cross-validation in R/04.
band_driv_age_sev <- function(x) band_with(x, c(-Inf, 20, 70, Inf), c("18-20", "21-70", "71+"))
