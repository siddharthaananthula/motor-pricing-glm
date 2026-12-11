# Profiles the raw data, applies the capping and banding rules, joins severity
# to policies, and makes a seeded 70/30 train/test split by policy.
# Inputs:  data/raw/freMTPL2freq.arff, data/raw/freMTPL2sev.arff
# Outputs: data/processed/policies.rds, data/processed/claims.rds,
#          outputs/tables/data_quality_summary.csv, outputs/tables/band_profile.csv

suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(readr); library(purrr)
})
source("R/functions.R")
SEED <- 2026

dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)
dir.create("outputs/tables", recursive = TRUE, showWarnings = FALSE)

read_arff <- function(p) suppressMessages(farff::readARFF(p, show.info = FALSE))
freq <- read_arff("data/raw/freMTPL2freq.arff") %>% as_tibble()
sev  <- read_arff("data/raw/freMTPL2sev.arff")  %>% as_tibble()

dq <- list()
add <- function(item, value) dq[[length(dq) + 1]] <<- tibble(item = item, value = as.character(value))

# ---- Raw profile ---------------------------------------------------------
add("Raw policies", nrow(freq))
add("Raw severity rows", nrow(sev))
add("Duplicate policy IDs", sum(duplicated(freq$IDpol)))
add("Missing values (policy file)", sum(is.na(freq)))
add("Missing values (severity file)", sum(is.na(sev)))
add("Raw total exposure (years)", round(sum(freq$Exposure), 1))
add("Policies with exposure > 1 year", sum(freq$Exposure > 1))
add("Raw claim count (ClaimNb)", sum(freq$ClaimNb))
add("Raw total claim amount", round(sum(sev$ClaimAmount)))

# ---- Reconcile frequency and severity -------------------------------------
# Severity rows whose policy is not in the policy file are dropped.
orphan <- !sev$IDpol %in% freq$IDpol
add("Severity rows with no matching policy (dropped)", sum(orphan))
add("Claim amount in those rows (dropped)", round(sum(sev$ClaimAmount[orphan])))
sev <- sev[!orphan, ]

# Many policies have ClaimNb > 0 but no claim amount. To keep frequency and
# severity consistent (so risk premium = frequency x severity reconciles to
# actual loss), the claim count is recounted from the severity file.
sev_n <- sev %>% count(IDpol, name = "n_sev")
chk <- freq %>% left_join(sev_n, by = "IDpol") %>% mutate(n_sev = coalesce(n_sev, 0L))
add("Policies with ClaimNb > 0 but no claim amount", sum(chk$ClaimNb > 0 & chk$n_sev == 0))
add("Claims with no claim amount (removed from count)", sum(chk$ClaimNb[chk$n_sev == 0]))
add("Policies where ClaimNb differs from amount rows (amount rows used)",
    sum(chk$ClaimNb != chk$n_sev & chk$n_sev > 0))

# ---- Claim count cap ------------------------------------------------------
add("Policies with more than 4 claims (capped to 4)", sum(chk$n_sev > CLAIM_NB_CAP))

# For capped policies keep the largest 4 claims so the claim rows match the count.
claims <- sev %>%
  group_by(IDpol) %>%
  arrange(desc(ClaimAmount), .by_group = TRUE) %>%
  mutate(claim_seq = row_number()) %>%
  ungroup() %>%
  filter(claim_seq <= CLAIM_NB_CAP)
add("Claim rows removed by claim count cap", nrow(sev) - nrow(claims))

# ---- Large-loss cap -------------------------------------------------------
claims <- claims %>%
  mutate(amount_capped = cap_claim_amt(ClaimAmount),
         excess = ClaimAmount - amount_capped)
add("Large-loss threshold per claim", LARGE_LOSS_CAP)
add("Claims above threshold", sum(claims$ClaimAmount > LARGE_LOSS_CAP))
add("Share of claims above threshold (%)", round(100 * mean(claims$ClaimAmount > LARGE_LOSS_CAP), 3))
add("Total loss before cap", round(sum(claims$ClaimAmount)))
add("Total loss removed by cap", round(sum(claims$excess)))
add("Share of loss removed by cap (%)", round(100 * sum(claims$excess) / sum(claims$ClaimAmount), 2))
large_loss_load <- sum(claims$ClaimAmount) / sum(claims$amount_capped)
add("Large-loss load factor (total / capped)", round(large_loss_load, 4))

# ---- Policy table ---------------------------------------------------------
pol_claims <- claims %>%
  group_by(IDpol) %>%
  summarise(claim_nb = n(), loss = sum(ClaimAmount), loss_capped = sum(amount_capped),
            .groups = "drop")

policies <- freq %>%
  left_join(pol_claims, by = "IDpol") %>%
  mutate(
    claim_nb    = coalesce(claim_nb, 0L),
    loss        = coalesce(loss, 0),
    loss_capped = coalesce(loss_capped, 0),
    exposure    = cap_exposure(Exposure),
    VehGas      = factor(VehGas),
    driv_age_band = band_driv_age(DrivAge),
    veh_age_band  = band_veh_age(VehAge),
    bm_band       = band_bonus_malus(BonusMalus),
    density_band  = band_density(Density),
    veh_power_grp = band_veh_power(VehPower)
  )

add("Exposure removed by 1-year cap (years)", round(sum(policies$Exposure - policies$exposure), 1))
add("Modelling policies", nrow(policies))
add("Modelling exposure (years)", round(sum(policies$exposure), 1))
add("Modelling claim count", sum(policies$claim_nb))
add("Modelling claim frequency (per year)", round(sum(policies$claim_nb) / sum(policies$exposure), 5))
add("Mean capped severity", round(sum(policies$loss_capped) / sum(policies$claim_nb), 1))

# Base level of each categorical factor = level with the most exposure.
factor_cols <- c("driv_age_band", "veh_age_band", "bm_band", "density_band",
                 "veh_power_grp", "Area", "VehBrand", "VehGas", "Region")
for (v in factor_cols) policies[[v]] <- relevel_by_exposure(policies[[v]], policies$exposure)

# ---- Train/test split (by policy) ----------------------------------------
set.seed(SEED)
policies$split <- ifelse(runif(nrow(policies)) < 0.7, "train", "test")
claims <- claims %>%
  left_join(policies %>% select(IDpol, split, all_of(factor_cols)), by = "IDpol")

split_sum <- policies %>% group_by(split) %>%
  summarise(policies = n(), exposure = sum(exposure), claims = sum(claim_nb),
            freq = claims / exposure, sev_capped = sum(loss_capped) / claims, .groups = "drop")
for (i in seq_len(nrow(split_sum))) {
  s <- split_sum[i, ]
  add(paste0(s$split, ": policies"), s$policies)
  add(paste0(s$split, ": exposure"), round(s$exposure, 1))
  add(paste0(s$split, ": claims"), s$claims)
  add(paste0(s$split, ": frequency"), round(s$freq, 5))
  add(paste0(s$split, ": mean capped severity"), round(s$sev_capped, 1))
}

# ---- One-way profile of each banded factor --------------------------------
band_profile <- map_dfr(factor_cols, function(v) {
  policies %>% group_by(level = as.character(.data[[v]])) %>%
    summarise(exposure = sum(exposure), claims = sum(claim_nb),
              frequency = claims / exposure,
              severity_capped = ifelse(claims > 0, sum(loss_capped) / claims, NA_real_),
              .groups = "drop") %>%
    mutate(factor = v, base = level == levels(policies[[v]])[1], .before = 1)
})

# ---- Save ----------------------------------------------------------------
dq <- bind_rows(dq)
write_csv(dq, "outputs/tables/data_quality_summary.csv")
write_csv(band_profile, "outputs/tables/band_profile.csv")
saveRDS(policies, "data/processed/policies.rds")
saveRDS(claims, "data/processed/claims.rds")
saveRDS(list(large_loss_load = large_loss_load, seed = SEED), "data/processed/constants.rds")

cat("\n==== Data-quality summary ====\n")
print(as.data.frame(dq), right = FALSE, row.names = FALSE)
cat("\n==== Exposure distribution (capped) ====\n")
print(round(quantile(policies$exposure, c(0, .01, .1, .25, .5, .75, .9, 1)), 4))
cat("\n==== Claim count per policy (after recount and cap) ====\n")
print(table(policies$claim_nb))
cat("\n==== Claim amount per claim (uncapped) ====\n")
print(round(quantile(claims$ClaimAmount, c(0, .1, .25, .5, .75, .9, .99, .999, 1)), 1))
cat("\n==== Most common claim amounts ====\n")
print(head(sort(table(round(claims$ClaimAmount, 2)), decreasing = TRUE), 5))
