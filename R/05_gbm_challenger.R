# GBM challenger for claim frequency: xgboost, Poisson objective, log(exposure) as base
# margin. Same train/test split as the GLM. Tuned with early stopping on a validation
# fold carved out of the training data.
# Inputs:  data/processed/policies.rds, freq_glm.rds
# Outputs: outputs/tables/gbm_*.csv, outputs/charts/chart3_double_lift.png,
#          data/processed/gbm_freq.rds, data/processed/gbm_test_preds.rds

suppressPackageStartupMessages({
  library(dplyr); library(readr); library(purrr); library(tidyr); library(ggplot2)
  library(xgboost); library(Matrix)
})
source("R/functions.R")

policies <- readRDS("data/processed/policies.rds")
freq_fit <- readRDS("data/processed/freq_glm.rds")
SEED <- readRDS("data/processed/constants.rds")$seed

# ---- Features ------------------------------------------------------------
# The GBM gets the raw (unbanded) variables, plus brand and region, so it can find its
# own shapes and interactions.
policies <- policies %>% mutate(log_density = log(Density), diesel = as.integer(VehGas == "Diesel"))
feature_formula <- ~ DrivAge + VehAge + BonusMalus + log_density + VehPower + diesel +
  VehBrand + Region - 1
make_dmatrix <- function(d) {
  x <- sparse.model.matrix(feature_formula, data = d)
  xgb.DMatrix(x, label = d$claim_nb, base_margin = log(d$exposure))
}
# Map each matrix column back to its source variable (for the interaction ranking).
source_var <- function(cols) {
  case_when(startsWith(cols, "VehBrand") ~ "VehBrand", startsWith(cols, "Region") ~ "Region",
            TRUE ~ cols)
}

train <- filter(policies, split == "train")
test  <- filter(policies, split == "test")
set.seed(SEED)
is_valid <- runif(nrow(train)) < 0.2
d_fit   <- make_dmatrix(train[!is_valid, ])
d_valid <- make_dmatrix(train[is_valid, ])
d_train <- make_dmatrix(train)
d_test  <- make_dmatrix(test)

# ---- Modest tuning: small grid, early stopping on the validation fold -----
grid <- expand_grid(max_depth = c(3, 5), min_child_weight = c(5, 50), eta = 0.05)
tune <- pmap_dfr(grid, function(max_depth, min_child_weight, eta) {
  params <- list(objective = "count:poisson", eval_metric = "poisson-nloglik",
                 max_depth = max_depth, min_child_weight = min_child_weight, eta = eta,
                 subsample = 0.8, colsample_bytree = 0.8, tree_method = "hist", seed = SEED)
  m <- xgb.train(params, d_fit, nrounds = 2000, evals = list(valid = d_valid),
                 early_stopping_rounds = 50, verbose = 0)
  best_iter <- xgb.attr(m, "best_iteration")
  best_iter <- as.integer(best_iter) + 1L   # stored 0-based
  pred <- predict(m, d_valid, iterationrange = c(1, best_iter))
  tibble(max_depth, min_child_weight, eta, best_nrounds = best_iter,
         valid_poisson_deviance = poisson_deviance(getinfo(d_valid, "label"), pred))
})
best <- tune %>% slice_min(valid_poisson_deviance, n = 1)

# Refit on the full training set with the chosen settings and number of rounds.
params <- list(objective = "count:poisson", max_depth = best$max_depth,
               min_child_weight = best$min_child_weight, eta = best$eta,
               subsample = 0.8, colsample_bytree = 0.8, tree_method = "hist", seed = SEED)
gbm <- xgb.train(params, d_train, nrounds = best$best_nrounds, verbose = 0)

# ---- GLM vs GBM on the test set ------------------------------------------
test$pred_glm <- predict(freq_fit$model, newdata = test, type = "response")
test$pred_gbm <- predict(gbm, d_test)   # includes the exposure base margin
null_rate <- sum(train$claim_nb) / sum(train$exposure)
test$pred_null <- null_rate * test$exposure

compare <- tibble(
  model = c("No-factor baseline", "Frequency GLM", "GBM (xgboost)"),
  test_poisson_deviance = c(poisson_deviance(test$claim_nb, test$pred_null),
                            poisson_deviance(test$claim_nb, test$pred_glm),
                            poisson_deviance(test$claim_nb, test$pred_gbm)),
  test_gini = c(0,
                gini_exposure(test$claim_nb, test$pred_glm / test$exposure, test$exposure),
                gini_exposure(test$claim_nb, test$pred_gbm / test$exposure, test$exposure)),
  predicted_claims = c(sum(test$pred_null), sum(test$pred_glm), sum(test$pred_gbm)),
  actual_claims = sum(test$claim_nb)
) %>% mutate(deviance_reduction_vs_baseline_pct = 100 * (1 - test_poisson_deviance / first(test_poisson_deviance)))

# ---- Chart 3: double lift ------------------------------------------------
# Sort test policies by GBM / GLM prediction ratio, cut into 10 equal-exposure groups,
# and compare each model's predicted frequency with the actual frequency.
test$ratio <- test$pred_gbm / test$pred_glm
test$dl_decile <- exposure_bands(test$ratio, test$exposure)
double_lift <- test %>% group_by(dl_decile) %>%
  summarise(exposure = sum(exposure), claims = sum(claim_nb),
            mean_ratio = sum(pred_gbm) / sum(pred_glm),
            actual = claims / exposure, glm = sum(pred_glm) / exposure,
            gbm = sum(pred_gbm) / exposure, .groups = "drop") %>%
  mutate(glm_abs_err = abs(glm / actual - 1), gbm_abs_err = abs(gbm / actual - 1))

p3 <- double_lift %>% select(dl_decile, Actual = actual, GLM = glm, GBM = gbm) %>%
  pivot_longer(-dl_decile, names_to = "series", values_to = "freq") %>%
  mutate(series = factor(series, levels = c("Actual", "GLM", "GBM"))) %>%
  ggplot(aes(factor(dl_decile), freq, colour = series, group = series)) +
  geom_line(linewidth = 0.8) + geom_point(size = 2.4) +
  scale_colour_manual(values = c(Actual = "#E45756", GLM = "#1F3A5F", GBM = "#59A14F"), name = NULL) +
  labs(title = "Double lift chart: GBM vs GLM claim frequency (test set)",
       subtitle = "Policies sorted by GBM / GLM predicted ratio, 10 groups of equal exposure. The better model tracks Actual.",
       x = "Group (1 = GBM predicts lowest relative to GLM)", y = "Claims per policy-year") +
  theme_minimal(base_size = 11) + theme(legend.position = "bottom", panel.grid.minor = element_blank())
ggsave("outputs/charts/chart3_double_lift.png", p3, width = 9, height = 5, dpi = 150, bg = "white")

# ---- Where does the GBM see interactions? (training data) ----------------
# SHAP interaction values on a random sample of training policies, summed over the
# one-hot columns of each variable. Pairs with large mean |interaction| are candidates
# for a GLM interaction term.
set.seed(SEED)
samp <- train[sample(nrow(train), 20000), ]
inter <- predict(gbm, make_dmatrix(samp), predinteraction = TRUE)
cols <- dimnames(inter)[[2]]
vars <- source_var(cols); vars[cols %in% c("BIAS", "(Intercept)")] <- "BIAS"
uv <- setdiff(unique(vars), "BIAS")
pair_strength <- expand_grid(var1 = uv, var2 = uv) %>% filter(var1 < var2) %>%
  mutate(mean_abs_interaction = map2_dbl(var1, var2, function(a, b) {
    ia <- which(vars == a); ib <- which(vars == b)
    s <- apply(inter[, ia, ib, drop = FALSE], 1, sum) * 2   # off-diagonal appears twice
    mean(abs(s))
  })) %>% arrange(desc(mean_abs_interaction))
main_strength <- tibble(var = uv, mean_abs_main = map_dbl(uv, function(a) {
  ia <- which(vars == a); mean(abs(apply(inter[, ia, ia, drop = FALSE], 1, sum)))
})) %>% arrange(desc(mean_abs_main))

# ---- GLM refinement suggested by the GBM ----------------------------------
# The strongest GBM interaction is bonus-malus x driver age. On training data the GLM
# under-predicts drivers aged 41+ at bonus-malus 61-80 and over-predicts them at 91-100:
# the single bonus-malus curve is set mostly by young drivers, who dominate the high
# bands because new drivers start at 100. Refinement: an extra bonus-malus adjustment
# for drivers aged 41+ (6 parameters; base = bonus-malus 50 or driver under 41).
add_bm_age41 <- function(d) {
  d$bm_age41 <- factor(ifelse(d$DrivAge >= 41, as.character(d$bm_band), "50"),
                       levels = natural_order(levels(d$bm_band)))
  d$bm_age41 <- relevel(d$bm_age41, ref = "50")
  d
}
train <- add_bm_age41(train); test <- add_bm_age41(test)
glm_ref <- glm(as.formula(paste("claim_nb ~", paste(c(freq_fit$factors, "bm_age41"), collapse = " + "))),
               family = poisson(link = "log"), offset = log(exposure), data = train)
test$pred_glm_ref <- predict(glm_ref, newdata = test, type = "response")
refine <- tibble(
  model = c("Frequency GLM", "GLM + bonus-malus x age 41+", "GBM (xgboost)"),
  parameters = c(length(coef(freq_fit$model)), length(coef(glm_ref)), NA),
  train_bic = c(BIC(freq_fit$model), BIC(glm_ref), NA),
  test_poisson_deviance = c(poisson_deviance(test$claim_nb, test$pred_glm),
                            poisson_deviance(test$claim_nb, test$pred_glm_ref),
                            poisson_deviance(test$claim_nb, test$pred_gbm)),
  test_gini = c(gini_exposure(test$claim_nb, test$pred_glm / test$exposure, test$exposure),
                gini_exposure(test$claim_nb, test$pred_glm_ref / test$exposure, test$exposure),
                gini_exposure(test$claim_nb, test$pred_gbm / test$exposure, test$exposure))
) %>% mutate(deviance_vs_glm_pct = 100 * (1 - test_poisson_deviance / first(test_poisson_deviance)))
# Share of the GLM-to-GBM deviance gap closed by the refinement.
gap_closed <- with(refine, (test_poisson_deviance[1] - test_poisson_deviance[2]) /
                            (test_poisson_deviance[1] - test_poisson_deviance[3]))
rel_ref <- broom::tidy(glm_ref) %>% filter(startsWith(term, "bm_age41")) %>%
  transmute(level = sub("bm_age41", "", term), extra_relativity_age41 = exp(estimate),
            ci_low = exp(estimate - 1.96 * std.error), ci_high = exp(estimate + 1.96 * std.error), p.value)

# ---- Save ----------------------------------------------------------------
write_csv(refine, "outputs/tables/glm_refinement_test.csv")
write_csv(rel_ref, "outputs/tables/glm_refinement_relativities.csv")
write_csv(tune, "outputs/tables/gbm_tuning.csv")
write_csv(compare, "outputs/tables/gbm_vs_glm_test.csv")
write_csv(double_lift, "outputs/tables/gbm_double_lift.csv")
write_csv(pair_strength, "outputs/tables/gbm_interaction_pairs.csv")
write_csv(main_strength, "outputs/tables/gbm_main_effects.csv")
invisible(xgb.save(gbm, "data/processed/gbm_freq.ubj"))
saveRDS(test %>% select(IDpol, exposure, claim_nb, pred_glm, pred_gbm), "data/processed/gbm_test_preds.rds")

op <- options(width = 160, pillar.sigfig = 6)
cat("\n==== Tuning (validation fold) ====\n"); print(tune)
cat("\n==== Test comparison ====\n"); print(compare, width = Inf)
cat("\n==== Double lift ====\n"); print(double_lift, width = Inf)
cat("\n==== Main-effect strength (SHAP, training sample) ====\n"); print(main_strength)
cat("\n==== Interaction pairs (SHAP, training sample) ====\n"); print(head(pair_strength, 10))
cat("\n==== GLM refinement ====\n"); print(refine, width = Inf)
cat("Share of GLM-to-GBM test deviance gap closed:", round(100 * gap_closed, 1), "%\n")
print(rel_ref)
options(op)
