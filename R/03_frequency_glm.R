# Claim frequency: Poisson GLM, log link, log(exposure) offset.
# Factor selection on the training set only; the test set is used once, at the end.
# Inputs:  data/processed/policies.rds
# Outputs: outputs/tables/freq_selection_steps.csv, freq_drop1.csv,
#          freq_relativities.csv, freq_test_metrics.csv,
#          outputs/charts/chart1_freq_relativities.png, data/processed/freq_glm.rds

suppressPackageStartupMessages({
  library(dplyr); library(readr); library(purrr); library(ggplot2); library(broom)
})
source("R/functions.R")
dir.create("outputs/charts", recursive = TRUE, showWarnings = FALSE)

policies <- readRDS("data/processed/policies.rds")
train <- filter(policies, split == "train")
test  <- filter(policies, split == "test")

candidates <- c("bm_band", "driv_age_band", "veh_age_band", "density_band",
                "veh_power_grp", "VehBrand", "VehGas", "Region")

fit_freq <- function(factors, data = train) {
  rhs <- if (length(factors)) paste(factors, collapse = " + ") else "1"
  glm(as.formula(paste("claim_nb ~", rhs)), family = poisson(link = "log"),
      offset = log(exposure), data = data)
}

# ---- Step 1: forward selection by AIC ------------------------------------
# At each step add the factor that lowers AIC the most. BIC is shown alongside as a
# stricter check, since with 474k policies AIC will accept almost any factor.
chosen <- character(0)
current <- fit_freq(chosen)
steps <- tibble(step = 0, added = "(intercept only)", df = 0,
                deviance = deviance(current), aic = AIC(current), bic = BIC(current))
remaining <- candidates
while (length(remaining)) {
  trials <- map(remaining, ~ fit_freq(c(chosen, .x)))
  aics <- map_dbl(trials, AIC)
  best <- which.min(aics)
  if (aics[best] >= AIC(current)) break
  chosen <- c(chosen, remaining[best])
  current <- trials[[best]]
  steps <- add_row(steps, step = length(chosen), added = remaining[best],
                   df = length(coef(current)) - 1, deviance = deviance(current),
                   aic = AIC(current), bic = BIC(current))
  remaining <- remaining[-best]
}
steps <- steps %>% mutate(deviance_drop = lag(deviance) - deviance,
                          aic_change = aic - lag(aic), bic_change = bic - lag(bic))

# ---- Step 2: final model -------------------------------------------------
# AIC keeps all 8 candidates because the training set is large. Keep only factors
# that also lower BIC when added; Region (21 parameters) and vehicle power do not.
final_factors <- steps$added[-1][steps$bic_change[-1] < 0]
glm_freq <- fit_freq(final_factors)

# ---- Step 3: significance of each factor in the final model --------------
d1 <- drop1(glm_freq, test = "Chisq")
drop_tab <- tibble(factor = rownames(d1)[-1], df = d1$Df[-1],
                   deviance_increase = d1$Deviance[-1] - d1$Deviance[1],
                   aic_increase = d1$AIC[-1] - d1$AIC[1],
                   p_value = d1$`Pr(>Chi)`[-1]) %>%
  arrange(desc(deviance_increase))

# ---- Step 4: Area instead of density band? -------------------------------
alt_area <- fit_freq(c(setdiff(final_factors, "density_band"), "Area"))
area_check <- tibble(model = c("Final model (density_band, 7 levels)", "Area instead (6 levels)"),
                     parameters = c(length(coef(glm_freq)), length(coef(alt_area))),
                     deviance = c(deviance(glm_freq), deviance(alt_area)),
                     aic = c(AIC(glm_freq), AIC(alt_area)),
                     bic = c(BIC(glm_freq), BIC(alt_area)))

# ---- Relativities --------------------------------------------------------
rel <- map_dfr(final_factors, function(v) {
  lv <- levels(train[[v]])
  # Wald 95% intervals (profile intervals are very slow at this size).
  co <- tidy(glm_freq) %>%
    filter(term %in% paste0(v, lv)) %>%
    mutate(conf.low = estimate - 1.96 * std.error, conf.high = estimate + 1.96 * std.error)
  expo <- train %>% group_by(level = as.character(.data[[v]])) %>%
    summarise(exposure = sum(exposure), claims = sum(claim_nb), .groups = "drop")
  tibble(factor = v, level = natural_order(lv)) %>%
    left_join(co %>% transmute(level = sub(v, "", term, fixed = TRUE),
                               estimate, std.error, conf.low, conf.high, p.value),
              by = "level") %>%
    mutate(relativity = exp(coalesce(estimate, 0)),
           ci_low = exp(coalesce(conf.low, 0)), ci_high = exp(coalesce(conf.high, 0)),
           base = is.na(estimate)) %>%
    left_join(expo, by = "level") %>%
    mutate(observed_freq = claims / exposure)
})

# ---- Test-set performance ------------------------------------------------
glm_null <- fit_freq(character(0))
pred_null <- predict(glm_null, newdata = test, type = "response")
pred_glm  <- predict(glm_freq, newdata = test, type = "response")
metrics <- tibble(
  model = c("No-factor baseline", "Frequency GLM"),
  test_poisson_deviance = c(poisson_deviance(test$claim_nb, pred_null),
                            poisson_deviance(test$claim_nb, pred_glm)),
  test_gini = c(gini_exposure(test$claim_nb, pred_null / test$exposure, test$exposure),
                gini_exposure(test$claim_nb, pred_glm / test$exposure, test$exposure)),
  predicted_claims = c(sum(pred_null), sum(pred_glm)),
  actual_claims = sum(test$claim_nb)
) %>% mutate(deviance_reduction_pct = 100 * (1 - test_poisson_deviance / first(test_poisson_deviance)))

# Lift: actual frequency by decile of predicted frequency (equal exposure).
test$freq_decile <- exposure_bands(pred_glm / test$exposure, test$exposure)
lift <- test %>% mutate(pred = pred_glm) %>% group_by(freq_decile) %>%
  summarise(exposure = sum(exposure), actual_freq = sum(claim_nb) / exposure,
            predicted_freq = sum(pred) / exposure, .groups = "drop")

# ---- Chart 1: relativities for the 3 most important factors --------------
top3 <- head(drop_tab$factor[drop_tab$factor %in% final_factors], 3)
labels <- c(bm_band = "Bonus-malus", driv_age_band = "Driver age",
            veh_age_band = "Vehicle age", density_band = "Population density",
            veh_power_grp = "Vehicle power", VehBrand = "Vehicle brand",
            VehGas = "Fuel type", Region = "Region")
chart_dat <- rel %>% filter(factor %in% top3) %>%
  mutate(x = factor(paste(factor, level, sep = "__"), levels = unique(paste(factor, level, sep = "__"))),
         factor = factor(labels[factor], levels = labels[top3]))
p1 <- ggplot(chart_dat, aes(x, relativity, group = 1)) +
  geom_hline(yintercept = 1, colour = "grey60", linetype = "dashed") +
  geom_errorbar(aes(ymin = ci_low, ymax = ci_high), width = 0.2, colour = "#4C78A8", alpha = 0.6) +
  geom_line(colour = "#4C78A8") +
  geom_point(aes(shape = base), size = 2.4, colour = "#1F3A5F") +
  scale_shape_manual(values = c(`FALSE` = 16, `TRUE` = 17), labels = c("Rating level", "Base level (1.00)"), name = NULL) +
  scale_x_discrete(labels = function(x) sub(".*__", "", x)) +
  scale_y_log10(breaks = c(0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.2, 1.3, 1.5, 2, 3, 4, 6, 8)) +
  facet_wrap(~ factor, scales = "free") +
  labs(title = "Claim frequency relativities: three most important rating factors",
       subtitle = "Poisson GLM on training data; bars show 95% confidence intervals; log scale, each panel has its own scale",
       x = NULL, y = "Relativity to base level") +
  theme_minimal(base_size = 11) +
  theme(axis.text.x = element_text(angle = 45, hjust = 1), legend.position = "bottom",
        panel.grid.minor = element_blank())
ggsave("outputs/charts/chart1_freq_relativities.png", p1, width = 10, height = 4.8, dpi = 150, bg = "white")

# ---- Save ----------------------------------------------------------------
write_csv(steps, "outputs/tables/freq_selection_steps.csv")
write_csv(drop_tab, "outputs/tables/freq_drop1.csv")
write_csv(area_check, "outputs/tables/freq_area_vs_density.csv")
write_csv(rel %>% select(factor, level, base, relativity, ci_low, ci_high, p.value,
                         exposure, claims, observed_freq),
          "outputs/tables/freq_relativities.csv")
write_csv(metrics, "outputs/tables/freq_test_metrics.csv")
write_csv(lift, "outputs/tables/freq_test_lift.csv")
saveRDS(list(model = glm_freq, factors = final_factors), "data/processed/freq_glm.rds")

op <- options(width = 140, pillar.sigfig = 6)
cat("\n==== Forward selection (training data) ====\n"); print(steps, n = Inf)
cat("\n==== Drop-one test on selected model ====\n"); print(drop_tab, n = Inf)
cat("\n==== Area vs density band ====\n"); print(area_check)
cat("\n==== Final factors ====\n"); print(final_factors)
cat("\n==== Test-set performance ====\n"); print(metrics, width = Inf)
cat("\n==== Test lift by predicted-frequency decile ====\n"); print(lift, n = Inf)
cat("\n==== Relativities ====\n")
print(rel %>% transmute(factor, level, relativity = round(relativity, 3),
                        ci = sprintf("%.3f-%.3f", ci_low, ci_high),
                        p = signif(p.value, 2), exposure = round(exposure),
                        observed_freq = round(observed_freq, 4)), n = Inf)
options(op)
