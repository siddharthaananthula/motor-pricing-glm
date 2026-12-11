# Claim severity: Gamma GLM, log link, on capped average claim amount per policy,
# weighted by claim count. Then risk premium = frequency x severity, checked against
# actual losses on the test set.
# Inputs:  data/processed/policies.rds, freq_glm.rds, constants.rds
# Outputs: outputs/tables/sev_*.csv, rp_*.csv, outputs/charts/chart2_rp_calibration.png,
#          data/processed/sev_glm.rds, data/processed/test_predictions.rds

suppressPackageStartupMessages({
  library(dplyr); library(readr); library(purrr); library(ggplot2); library(broom); library(tidyr)
})
source("R/functions.R")

policies <- readRDS("data/processed/policies.rds")
freq_fit <- readRDS("data/processed/freq_glm.rds")
const    <- readRDS("data/processed/constants.rds")
claims   <- readRDS("data/processed/claims.rds")

# Large-loss load from TRAINING claims only (total loss / capped loss), so no test
# information is used. The whole-portfolio figure in constants.rds is for reference only.
LL_LOAD <- with(filter(claims, split == "train"), sum(ClaimAmount) / sum(amount_capped))

train <- filter(policies, split == "train")
test  <- filter(policies, split == "test")

# Severity data: one row per policy with claims; response = average capped claim.
policies$driv_age_sev <- relevel(band_driv_age_sev(policies$DrivAge), ref = "21-70")
train <- filter(policies, split == "train")
test  <- filter(policies, split == "test")
sev_train <- train %>% filter(claim_nb > 0) %>% mutate(avg_sev = loss_capped / claim_nb)
sev_test  <- test  %>% filter(claim_nb > 0) %>% mutate(avg_sev = loss_capped / claim_nb)
gamma_dev <- function(y, mu, w) 2 * sum(w * (-log(y / mu) + (y - mu) / mu))

candidates <- c("driv_age_band", "bm_band", "veh_age_band", "density_band",
                "veh_power_grp", "VehBrand", "VehGas", "Region")

fit_sev <- function(factors, data = sev_train) {
  rhs <- if (length(factors)) paste(factors, collapse = " + ") else "1"
  glm(as.formula(paste("avg_sev ~", rhs)), family = Gamma(link = "log"),
      weights = claim_nb, data = data)
}

# ---- Forward selection ---------------------------------------------------
# Add the factor with the lowest BIC, but only if it lowers BIC AND passes an F-test
# at the 1% level (F-test because the Gamma dispersion is estimated).
chosen <- character(0)
current <- fit_sev(chosen)
steps <- tibble(step = 0, added = "(intercept only)", parameters = 1,
                deviance = deviance(current), bic = BIC(current), f_p_value = NA_real_)
remaining <- candidates
repeat {
  trials <- map(remaining, ~ fit_sev(c(chosen, .x)))
  bics <- map_dbl(trials, BIC)
  best <- which.min(bics)
  p <- anova(current, trials[[best]], test = "F")$`Pr(>F)`[2]
  if (bics[best] >= BIC(current) || p >= 0.01) break
  chosen <- c(chosen, remaining[best]); current <- trials[[best]]
  steps <- add_row(steps, step = length(chosen), added = remaining[best],
                   parameters = length(coef(current)), deviance = deviance(current),
                   bic = BIC(current), f_p_value = p)
  remaining <- remaining[-best]
  if (!length(remaining)) break
}
selected_by_bic <- chosen

# ---- Choose the severity structure by 5-fold cross-validation on training ----
# Severity is noisy (median claim 1,172 in every driver-age band; averages are driven by a
# thin tail), so a factor that passes an in-sample test may not hold up on new data.
# Compare three simple structures on out-of-fold Gamma deviance, using training data only.
structures <- list(`Flat (no factors)` = character(0),
                   `Driver age, 8 bands` = "driv_age_band",
                   `Driver age, 3 bands (18-20, 21-70, 71+)` = "driv_age_sev")
set.seed(const$seed)
fold <- sample(rep(1:5, length.out = nrow(sev_train)))
cv <- imap_dfr(structures, function(fs, nm) {
  dev <- map_dbl(1:5, function(k) {
    m <- fit_sev(fs, data = sev_train[fold != k, ])
    hold <- sev_train[fold == k, ]
    gamma_dev(hold$avg_sev, predict(m, hold, type = "response"), hold$claim_nb)
  })
  tibble(structure = nm, parameters = 1 + sum(map_int(fs, ~ nlevels(sev_train[[.x]]) - 1L)),
         cv_gamma_deviance = sum(dev))
}) %>% mutate(vs_flat_pct = 100 * (1 - cv_gamma_deviance / first(cv_gamma_deviance)))
best_structure <- cv$structure[which.min(cv$cv_gamma_deviance)]
sev_factors <- structures[[best_structure]]
glm_sev <- fit_sev(sev_factors)

# One-factor screen on the training data, for the notes.
null_sev <- fit_sev(character(0))
screen <- map_dfr(candidates, function(v) {
  m <- fit_sev(v)
  tibble(factor = v, bic_change = BIC(m) - BIC(null_sev),
         f_p_value = anova(null_sev, m, test = "F")$`Pr(>F)`[2])
}) %>% arrange(bic_change)

# ---- Severity relativities -----------------------------------------------
disp <- summary(glm_sev)$dispersion
rel_sev <- map_dfr(sev_factors, function(v) {
  lv <- levels(sev_train[[v]])
  co <- tidy(glm_sev) %>% filter(term %in% paste0(v, lv)) %>%
    mutate(conf.low = estimate - 1.96 * std.error, conf.high = estimate + 1.96 * std.error)
  cnt <- sev_train %>% group_by(level = as.character(.data[[v]])) %>%
    summarise(claims = sum(claim_nb), observed_sev = sum(loss_capped) / claims, .groups = "drop")
  tibble(factor = v, level = natural_order(lv)) %>%
    left_join(co %>% transmute(level = sub(v, "", term, fixed = TRUE),
                               estimate, conf.low, conf.high, p.value), by = "level") %>%
    mutate(relativity = exp(coalesce(estimate, 0)), ci_low = exp(coalesce(conf.low, 0)),
           ci_high = exp(coalesce(conf.high, 0)), base = is.na(estimate)) %>%
    left_join(cnt, by = "level")
})
sev_base <- exp(coef(glm_sev)[["(Intercept)"]])

# Severity on the test set: weighted Gamma deviance vs intercept-only.
# Test-set check of every structure compared in CV (the choice itself used training data only).
cv_models <- map(structures, fit_sev)
sev_metrics <- tibble(
  model = ifelse(names(cv_models) == best_structure, paste(names(cv_models), "(selected)"), names(cv_models)),
  test_gamma_deviance = map_dbl(cv_models, ~
    gamma_dev(sev_test$avg_sev, predict(.x, sev_test, type = "response"), sev_test$claim_nb)),
  predicted_capped_loss = map_dbl(cv_models, ~
    sum(predict(.x, sev_test, type = "response") * sev_test$claim_nb)),
  actual_capped_loss = sum(sev_test$loss_capped)
) %>% mutate(deviance_reduction_pct = 100 * (1 - test_gamma_deviance / first(test_gamma_deviance)))

# ---- Risk premium on the test set ----------------------------------------
test <- test %>% mutate(
  freq_rate = predict(freq_fit$model, newdata = test, type = "response") / exposure,
  sev_pred  = predict(glm_sev, newdata = test, type = "response"),
  rp_capped_rate = risk_premium(freq_rate, sev_pred),         # per policy-year, capped basis
  rp_rate        = rp_capped_rate * LL_LOAD,                  # including large-loss load
  pred_capped    = rp_capped_rate * exposure,
  pred_total     = rp_rate * exposure,
  pred_claims    = freq_rate * exposure
)

overall <- tibble(
  basis = c("Capped losses (risk premium excl. large-loss load)",
            "All losses (risk premium incl. large-loss load)"),
  predicted = c(sum(test$pred_capped), sum(test$pred_total)),
  actual    = c(sum(test$loss_capped), sum(test$loss))
) %>% mutate(actual_to_predicted = actual / predicted)

by_band <- map_dfr(c("bm_band", "driv_age_band", "density_band", "veh_age_band"), function(v) {
  test %>% group_by(level = as.character(.data[[v]])) %>%
    summarise(predicted_claims = sum(pred_claims), exposure = sum(exposure), claims = sum(claim_nb),
              predicted_capped = sum(pred_capped), actual_capped = sum(loss_capped),
              predicted_total = sum(pred_total), actual_total = sum(loss), .groups = "drop") %>%
    mutate(factor = v, level = factor(level, levels = natural_order(level)), .before = 1) %>%
    arrange(level) %>% mutate(level = as.character(level))
}) %>% mutate(ae_claims = claims / predicted_claims,
              ae_capped = actual_capped / predicted_capped, ae_total = actual_total / predicted_total)

# ---- Chart 2: calibration by risk-premium decile -------------------------
test$rp_decile <- exposure_bands(test$rp_capped_rate, test$exposure)
deciles <- test %>% group_by(rp_decile) %>%
  summarise(exposure = sum(exposure), claims = sum(claim_nb),
            predicted_capped = sum(pred_capped) / exposure,
            actual_capped    = sum(loss_capped) / exposure,
            predicted_total  = sum(pred_total) / exposure,
            actual_total     = sum(loss) / exposure, .groups = "drop") %>%
  mutate(ae_capped = actual_capped / predicted_capped)

chart_dat <- deciles %>%
  select(rp_decile, Predicted = predicted_capped, Actual = actual_capped) %>%
  pivot_longer(-rp_decile, names_to = "series", values_to = "value")
p2 <- ggplot(chart_dat, aes(factor(rp_decile), value, colour = series, group = series)) +
  geom_line(linewidth = 0.8) + geom_point(size = 2.4) +
  scale_colour_manual(values = c(Actual = "#E45756", Predicted = "#1F3A5F"), name = NULL) +
  scale_y_continuous(labels = scales::label_comma()) +
  labs(title = "Risk premium calibration on the test set",
       subtitle = "Policies split into 10 groups of equal exposure by predicted risk premium; capped losses (100,000 per claim)",
       x = "Predicted risk-premium decile (1 = lowest)", y = "Loss per policy-year") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom", panel.grid.minor = element_blank())
ggsave("outputs/charts/chart2_rp_calibration.png", p2, width = 9, height = 5, dpi = 150, bg = "white")

# ---- Save ----------------------------------------------------------------
write_csv(steps, "outputs/tables/sev_selection_steps.csv")
write_csv(cv, "outputs/tables/sev_cv_structures.csv")
write_csv(tibble(item = c("Large-loss load (training claims)", "Large-loss load (test claims, for reference)"),
                 value = c(LL_LOAD, with(filter(claims, split == "test"), sum(ClaimAmount) / sum(amount_capped)))),
          "outputs/tables/large_loss_load.csv")
write_csv(screen, "outputs/tables/sev_one_factor_screen.csv")
write_csv(rel_sev %>% select(factor, level, base, relativity, ci_low, ci_high, p.value, claims, observed_sev),
          "outputs/tables/sev_relativities.csv")
write_csv(sev_metrics, "outputs/tables/sev_test_metrics.csv")
write_csv(overall, "outputs/tables/rp_test_overall.csv")
write_csv(by_band, "outputs/tables/rp_test_by_band.csv")
write_csv(deciles, "outputs/tables/rp_test_deciles.csv")
saveRDS(list(model = glm_sev, factors = sev_factors, base_severity = sev_base, large_loss_load = LL_LOAD),
        "data/processed/sev_glm.rds")
saveRDS(test %>% select(IDpol, exposure, claim_nb, loss, loss_capped, freq_rate, sev_pred,
                        rp_capped_rate, rp_rate), "data/processed/test_predictions.rds")

op <- options(width = 160, pillar.sigfig = 5)
cat("\nSeverity training data:", nrow(sev_train), "policies,", sum(sev_train$claim_nb), "claims\n")
cat("\n==== One-factor screen ====\n"); print(screen)
cat("\n==== Forward selection (BIC + F-test) ====\n"); print(steps)
cat("\n==== 5-fold CV on training data ====\n"); print(cv, width = Inf)
cat("Chosen:", best_structure, "\n")
cat("Large-loss load (training):", round(LL_LOAD, 4), "\n")
cat("\nGamma dispersion:", round(disp, 3), " Base severity:", round(sev_base, 1), "\n")
cat("\n==== Severity relativities ====\n")
print(rel_sev %>% transmute(factor, level, relativity = round(relativity, 3),
                            ci = sprintf("%.3f-%.3f", ci_low, ci_high), p = signif(p.value, 2),
                            claims, observed_sev = round(observed_sev)), n = Inf)
cat("\n==== Severity test metrics ====\n"); print(sev_metrics, width = Inf)
cat("\n==== Risk premium: test overall ====\n"); print(overall, width = Inf)
cat("\n==== Risk premium: test by band ====\n"); print(by_band %>% mutate(across(where(is.double), ~ round(.x, 3))), n = Inf, width = Inf)
cat("\n==== Risk premium deciles ====\n"); print(deciles, width = Inf)
options(op)
