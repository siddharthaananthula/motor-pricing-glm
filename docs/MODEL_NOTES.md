# Model notes

Working notes behind the pricing paper. Every number comes from a file in
`outputs/tables/`.

## Phase 2: claim frequency GLM

**Model.** Poisson GLM with a log link and `log(exposure)` as an offset, so the model
predicts claims per year and each factor acts multiplicatively. All factor choices were
made on the training set (474,227 policies); the test set (203,786 policies) was used
once, at the end.

### How the factors were chosen

1. **Candidates.** Bonus-malus, driver age, vehicle age, density (all banded), vehicle
   power (grouped), vehicle brand, fuel type and region. Area was held back because it is a
   coarser version of density.
2. **Forward selection by AIC** (`freq_selection_steps.csv`). Starting from an
   intercept-only model, add the factor that lowers AIC the most, and repeat. All 8 factors
   lower AIC, which is expected with this many policies: AIC's penalty of 2 per parameter is
   small next to the deviance gains from such a large data set.
3. **BIC as a stricter test.** BIC charges about 13 per parameter here (log of 474,227).
   Region (21 parameters) and vehicle power (8 parameters) **increase** BIC, so they are
   left out. The other 6 factors are kept.
4. **Significance in the final model** (`freq_drop1.csv`). Dropping any of the 6 factors
   raises deviance significantly (all p-values below 1e-20). Ranked by deviance increase:
   bonus-malus, driver age, density, vehicle brand, vehicle age, fuel type.
5. **Area vs density band** (`freq_area_vs_density.csv`). Using Area instead of the 7
   density bands gives an almost identical fit (BIC 150,063 vs 150,075). Density bands are
   kept because they rate on a measured variable rather than a pre-grouped code. Area would
   be an equally acceptable choice.

### Do the relativities make sense?

- **Bonus-malus** rises steeply, from 1.00 at the base level of 50 to 8.11 at 101 and
  above. This is the strongest factor, as expected: it is built from each driver's own claim
  history. The dip at 71-80 (2.46, below 61-70 at 2.64) sits inside overlapping confidence
  intervals and would normally be smoothed before use.
- **Driver age** looks odd at first: drivers aged 26-30 come out at 0.55 and 21-25 at 0.70,
  even though their raw claim frequency is above the base. The reason is that new French
  drivers start at a bonus-malus of 100, so bonus-malus has already captured most of the
  young-driver effect. Driver age only adjusts what is left. It is shown as fitted, but
  should be read together with bonus-malus, never on its own.
- **Density** rises smoothly from 0.87 (rural) to 1.35 (most urban). Sensible.
- **Vehicle age** is flat to 10 years, then falls to 0.56 for vehicles 21 years and older.
  Sensible: older cars are driven less.
- **Fuel type.** Diesel 1.16, consistent with diesel cars doing more kilometres.
- **Vehicle brand.** Mostly close to 1.00. B12 (0.77) and B11 (1.28) are the only clear
  departures. B14 and B13 have wide intervals.

### Test-set performance

See `freq_test_metrics.csv` and `freq_test_lift.csv`. The GLM lowers test Poisson deviance
by 4.6% compared with a no-factor model and has a Gini of 0.287. The highest predicted
decile has an actual frequency 5.4 times that of the lowest. A deviance reduction of a few
percent is normal for claim frequency, where most of the variation is random.

## Phase 3: claim severity GLM and risk premium

**Model.** Gamma GLM with a log link. The response is each policy's average capped claim
(claims capped at 100,000), weighted by its number of claims. Training data: 17,493
policies with 18,510 claims.

### Why severity needs fewer factors

- There are far fewer data points: 18,510 claims against 474,227 policies for frequency.
- Claim size depends mostly on the accident itself, which rating factors know little about.
- Many claims are settled at fixed amounts. The median claim is 1,172 in every driver-age
  band, so differences in average severity come from a thin tail of larger claims, which is
  noisy.

### How the factors were chosen

1. **One-factor screen** (`sev_one_factor_screen.csv`). Only driver age (p = 0.000006) and
   bonus-malus (p = 0.002) pass a 1% F-test on their own. Density, vehicle age and fuel
   type make BIC worse.
2. **Forward selection** (BIC and an F-test at 1%, `sev_selection_steps.csv`). Driver age
   enters. Nothing else passes once driver age is in.
3. **Cross-validation on training data** (`sev_cv_structures.csv`). Because severity is
   noisy, three structures were compared on 5-fold out-of-fold Gamma deviance: flat, driver
   age in 8 bands, and driver age in 3 bands (18-20, 21-70, 71+). The 8 bands do best
   (0.76% better than flat; 3 bands 0.63%), so the 8-band model was chosen.

The cross-validation step was added after a first test-set check showed the 8-band model
doing slightly worse than a flat severity. The choice was then made on training data only,
so that the test set would not be used to tune the model.

### Severity relativities (driver age, base 41-50 = 1.00)

18-20: 1.76, 21-25: 1.23, 26-30: 1.22, 31-40: 1.20, 51-60: 1.05, 61-70: 1.07, 71+: 1.45.
Base severity (41-50) is 1,648.

### Test-set result: severity is weak

| Structure | Test Gamma deviance | Change vs flat |
|---|---|---|
| Flat | 10,460 | |
| Driver age, 8 bands (selected) | 10,514 | -0.5% (worse) |
| Driver age, 3 bands | 10,398 | +0.6% (better) |

The training data and test data disagree about the middle age bands. Average severity for
ages 26-30 is 2,010 in training but 1,479 in test. Only the youngest and oldest bands look
stable. In practice the middle-age severity relativities should be credibility-weighted
towards 1.00, or a 3-band structure used. Either way, severity adds little to the ranking of
risks. Most of the ranking comes from frequency.

### Risk premium

Risk premium per policy-year = predicted frequency x predicted capped severity x large-loss
load (1.2928, from training claims).

**Test set totals** (`rp_test_overall.csv`):

| Basis | Predicted | Actual | Actual / predicted |
|---|---|---|---|
| Capped losses, no load | 14,932,234 | 14,451,674 | 0.968 |
| All losses, with load | 19,304,850 | 14,866,045 | 0.770 |

On capped losses the model is within about 3% overall. On all losses it over-predicts by 23%,
because the test set happened to contain few large claims (excess above the cap is 3% of
capped losses in test against 29% in training). Large losses are too rare for a 30% sample to
check the load. The load should be set from a longer claims history.

**By band** (`rp_test_by_band.csv`): the frequency actual-to-predicted ratio is between 0.92
and 1.11 in every band of bonus-malus, driver age, density and vehicle age. The
capped-loss ratio ranges more widely (0.69 to 1.25) because of severity noise. The largest
gaps are driver ages 26-40 (0.78 to 0.80) and 41-60 (1.13 to 1.15), which matches the
severity disagreement above.

**Chart 2** (`chart2_rp_calibration.png`): actual capped loss rises with predicted risk
premium across the deciles, from 77 per policy-year in the lowest decile to 341 in the
highest. Predicted is 62 and 364 in those deciles.

## Phase 4: GBM challenger (claim frequency)

**Model.** xgboost with a Poisson objective. `log(exposure)` is the base margin, the GBM
equivalent of the GLM offset. It uses the same train/test split as the GLM. The GBM gets the
raw, unbanded variables (driver age, vehicle age, bonus-malus, log density, vehicle power,
fuel), plus brand and region, so it can find its own shapes.

**Tuning** (`gbm_tuning.csv`). 20% of the training data was held back as a validation
fold. A small grid was tried: tree depth 3 or 5, minimum child weight 5 or 50, learning
rate 0.05, with early stopping after 50 rounds without improvement. Best: depth 5, minimum
child weight 50, 450 rounds. The model was then refitted on the full training set with
these settings.

### GBM vs GLM on the test set (`gbm_vs_glm_test.csv`)

| Model | Test Poisson deviance | Reduction vs baseline | Gini |
|---|---|---|---|
| No-factor baseline | 51,464 | | 0 |
| Frequency GLM | 49,080 | 4.6% | 0.287 |
| GBM | 48,221 | 6.3% | 0.325 |

**Chart 3** (`chart3_double_lift.png`, `gbm_double_lift.csv`). Test policies are sorted by
the ratio of GBM to GLM prediction. Where the two models disagree most, the GBM is close to
actual and the GLM is not. In the group where the GBM predicts lowest relative to the GLM,
actual frequency is 0.055, the GBM predicts 0.060 and the GLM 0.098. In the opposite group
actual is 0.138, the GBM 0.133 and the GLM 0.081.

### Using the GBM to improve the GLM

SHAP interaction values on 20,000 training policies (`gbm_interaction_pairs.csv`) rank
**bonus-malus x driver age** as the strongest interaction, nearly twice the next pair
(bonus-malus x brand).

On training data, the GLM's errors line up with this. The single bonus-malus curve is set
mostly by young drivers, who make up most of the high bands because new drivers start at
100. For drivers aged 41 and over it under-predicts at bonus-malus 61-80 (A/E up to 1.57)
and over-predicts at 91-100 (A/E down to 0.53).

**Refinement tested:** one extra bonus-malus adjustment for drivers aged 41+ (6 parameters,
`glm_refinement_*.csv`). Extra relativities for drivers 41+: 51-60 1.33, 61-70 1.54,
71-80 1.21, 81-90 1.10 (not significant), 91-100 0.69, 101+ 0.91 (not significant).

| Model | Parameters | Train BIC | Test deviance | Gini |
|---|---|---|---|---|
| Frequency GLM | 37 | 150,075 | 49,080 | 0.287 |
| GLM + bonus-malus x age 41+ | 43 | 149,996 | 49,015 | 0.291 |
| GBM | | | 48,221 | 0.325 |

**The gain is real but small.** Test deviance improves by 0.13%, closing 7.6% of the gap
between the GLM and the GBM. Most of the GBM's advantage comes from many small effects:
finer bonus-malus and age shapes, and weaker interactions with brand, density and region.
None of these is large enough on its own to justify a GLM term.

### Trade-off

The GLM's relativities are transparent: each one can be read, challenged, smoothed and
typed into a rating table. The GBM fits better (test deviance 1.75% lower than the GLM, Gini
0.325 against 0.287), but its predictions come from hundreds of trees. That makes it harder
to explain to a pricing committee or regulator, and harder to put into a rating engine
built on factor tables. The practical role for the GBM here is as a diagnostic: it shows
where the GLM is missing structure, and the GLM is refined where the evidence is strongest.
