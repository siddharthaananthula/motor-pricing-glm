# Motor pricing GLM: frequency, severity and a GBM challenger

> **Disclaimer.** This is an illustrative pricing model built on public historical French
> motor third-party liability data. It is not a filed rate, has not been reviewed for any real
> portfolio, and must not be used to price real policies. It contains no expense, commission
> or profit loadings.

## What this shows

An end-to-end insurance pricing workflow in R, on 678,013 motor policies:

1. **Data preparation.** Exposure, claim count and large-loss capping, banding of
   continuous rating factors, and a seeded 70/30 train/test split by policy.
2. **Claim frequency.** A Poisson GLM with a log(exposure) offset, with factors selected by
   AIC, BIC and significance tests, and a relativities table for every factor.
3. **Claim severity.** A Gamma GLM on capped claim amounts, with its structure chosen by
   cross-validation.
4. **Risk premium.** Frequency x severity x large-loss load, checked against actual losses
   on the test set.
5. **Challenger.** An xgboost GBM with a Poisson objective and exposure offset, compared with
   the GLM and used to test one GLM refinement.
6. **Pricing paper.** A one-page write-up for a pricing manager:
   [docs/PRICING_PAPER.md](docs/PRICING_PAPER.md).

## Method in plain English

- **How often people claim (frequency).** For each policy the model predicts claims per
  year. Each rating factor multiplies a base rate by a *relativity*. For example, a
  bonus-malus of 101+ multiplies the base frequency by 8.11. Factors were kept only if they
  improved BIC, a test that penalises extra parameters hard enough to matter on a data set
  this large.
- **How much a claim costs (severity).** Claims are capped at 100,000 so a few huge losses
  do not dominate. Only driver age affects severity, and only weakly.
- **Expected cost (risk premium).** Frequency x severity, scaled up by a flat large-loss load
  (1.2928, from training claims) to add back the cost of claims above the cap.
- **Checking against a GBM.** A gradient boosting model is free to find any shape or
  interaction. Where it beats the GLM, it shows what the GLM is missing.

Detailed reasoning for every decision: [docs/DATA_NOTES.md](docs/DATA_NOTES.md) and
[docs/MODEL_NOTES.md](docs/MODEL_NOTES.md).

## Results (test set: 203,786 policies, 7,895 claims)

| Measure | No-factor baseline | Frequency GLM | GLM + bonus-malus x age 41+ | GBM (xgboost) |
|---|---|---|---|---|
| Poisson deviance | 51,464 | 49,080 | 49,015 | 48,221 |
| Deviance reduction vs baseline | | 4.6% | 4.8% | 6.3% |
| Gini | 0 | 0.287 | 0.291 | 0.325 |

| Risk premium check | Predicted | Actual | Actual / predicted |
|---|---|---|---|
| Capped losses (main result) | 14,932,234 | 14,451,674 | 0.968 |
| All losses, incl. large-loss load | 19,304,850 | 14,866,045 | 0.770 |

- The GLM's highest predicted-frequency decile has 5.4 times the actual claim frequency of its
  lowest.
- Frequency actual / predicted is between 0.92 and 1.11 in every band of bonus-malus, driver
  age, density and vehicle age.
- The all-loss ratio is low because the three largest claims all fell in the training set.
  A 30% test sample cannot validate a large-loss load (see the pricing paper).
- The GLM refinement suggested by the GBM is real but small: it closes 7.6% of the GLM-to-GBM
  deviance gap.

## Charts

**Chart 1: frequency relativities for the three most important factors**

![Chart 1](outputs/charts/chart1_freq_relativities.png)

**Chart 2: risk premium calibration by predicted decile (capped losses)**

![Chart 2](outputs/charts/chart2_rp_calibration.png)

**Chart 3: double lift, GBM vs GLM**

![Chart 3](outputs/charts/chart3_double_lift.png)

## How to run

Requires R 4.4 (tested on 4.4.1, Windows). From the project folder:

```r
renv::restore()             # install the pinned package versions
source("R/00_packages.R")   # check package versions
```

```sh
Rscript R/01_download_data.R          # download from OpenML and check MD5
Rscript R/02_prepare_data.R           # clean, cap, band, split 70/30
Rscript R/03_frequency_glm.R          # frequency GLM, relativities, Chart 1 (about 10 minutes)
Rscript R/04_severity_risk_premium.R  # severity GLM, risk premium, Chart 2
Rscript R/05_gbm_challenger.R         # xgboost challenger, Chart 3, GLM refinement (about 10 minutes)
Rscript -e "testthat::test_dir('tests/testthat')"   # tests for capping, banding, risk premium
```

Or run everything, including the tests, with one command: `Rscript R/run_all.R`.

Results are written to `outputs/tables/` (CSV) and `outputs/charts/` (PNG).

## Project layout

```
R/                  pipeline scripts, run in numbered order; functions.R holds the shared rules
data/raw/           downloaded data (not committed)
data/processed/     cleaned data and fitted models (not committed)
outputs/tables/     relativities, model comparisons, data-quality summary
outputs/charts/     Charts 1 to 3
docs/               pricing paper, data notes, model notes
tests/testthat/     tests for capping, banding and risk-premium rules
```

## Data source and licence

French motor third-party liability data, freMTPL2freq (678,013 policies) and freMTPL2sev
(26,639 claims), downloaded from OpenML datasets
[41214](https://www.openml.org/d/41214) and [41215](https://www.openml.org/d/41215).
OpenML labels both CC0. They were uploaded from the CASdatasets R package
(C. Dutang and A. Charpentier (2018), *CASdatasets: Insurance datasets*), which is licensed
GPL (>= 2). Because the two labels disagree, the data is not included in this repository.
`R/01_download_data.R` downloads it and checks the MD5 checksums.

## Disclaimer

Illustrative model on historical French data, built for a portfolio. It is not a filed rate
or pricing advice. It contains no expense, commission or profit loadings.
