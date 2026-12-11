# Pricing paper: motor third-party liability risk premium

**For:** Pricing Manager · **Status:** illustrative model, not a filed rate

> This paper describes an illustrative model built on public historical French motor data.
> It is not a rate for any real portfolio. It contains no expense, commission or profit
> loadings.

## 1. Objective

Estimate the expected claims cost (risk premium) per policy-year from rating factors, using
a frequency GLM x severity GLM structure. Then test whether a gradient boosting model (GBM)
shows structure the GLM is missing.

## 2. Data

French motor third-party liability data (freMTPL2, OpenML 41214/41215): 678,013 policies,
358,360 policy-years, 26,405 claims with a recorded amount. Data was split at random by
policy into 70% for fitting (474,227) and 30% for testing (203,786). All results below are on
the test set unless stated.

Key data decisions:
- exposure capped at 1 year
- claims capped at 4 per policy
- claim amounts capped at 100,000 per claim, which removes 17.7% of total loss
- continuous factors grouped into bands

## 3. Method

- **Frequency:** Poisson GLM with log link and exposure offset. Factors chosen by BIC, a
  stricter test than AIC, which accepts almost any factor on 474,000 policies.
- **Severity:** Gamma GLM with log link on capped average claim size, weighted by claim
  count. The structure was chosen by 5-fold cross-validation on training data.
- **Risk premium** = frequency x severity x large-loss load.
- **Challenger:** xgboost with a Poisson objective and an exposure offset, compared on test
  deviance, Gini and a double lift chart.

## 4. Key relativities (frequency, base level = 1.00)

| Factor | Lowest | Highest |
|---|---|---|
| Bonus-malus | 50: 1.00 | 101+: 8.11 (91-100: 4.01) |
| Population density | 1-50: 0.87 | 5001+: 1.35 |
| Vehicle age | 21+: 0.56 | 1-2: 1.03 |
| Fuel | Regular: 1.00 | Diesel: 1.16 |
| Vehicle brand | B12: 0.77 | B11: 1.28 |
| Driver age | 26-30: 0.55 | 18-20: 1.16 |

**Why young-driver relativities look low.** New drivers in this market start on a
bonus-malus of 100, which is a high-risk level. Bonus-malus therefore already charges most
young drivers for their inexperience. Driver age only adjusts for what bonus-malus has not
already captured. Drivers aged 26-30 at 0.55 does **not** mean they are low risk: their raw
claim frequency is above average. These two factors must be read and changed together.

**Severity** varies only by driver age: 18-20 at 1.76 and 71+ at 1.45 relative to 41-50.
The middle bands sit between 1.05 and 1.23.

## 5. Results

| Measure (test set) | Frequency GLM | GBM |
|---|---|---|
| Poisson deviance reduction vs no factors | 4.6% | 6.3% |
| Gini | 0.287 | 0.325 |

- **Ranking.** The GLM's highest-risk 10% of policies have 5.4 times the claim frequency of
  its lowest 10%.
- **Calibration.** On capped losses, actual / predicted risk premium is **0.968** overall.
  This is the main calibration result. Frequency actual / predicted is between 0.92 and 1.11
  in every band of bonus-malus, driver age, density and vehicle age.
- **Frequency carries most of the risk signal.** Severity adds little: on test data the
  driver-age severity model is 0.5% worse than a flat severity.
- **GBM.** The double lift chart shows the GBM is closer to actual claims wherever the two
  models disagree. Its strongest interaction is bonus-malus x driver age. A GLM refinement
  adding a separate bonus-malus adjustment for drivers aged 41+ improves test deviance by
  only 0.13% (Gini 0.291), closing 7.6% of the gap to the GBM.

## 6. Recommendation

1. **Adopt the six-factor frequency GLM** (bonus-malus, driver age, density, vehicle age,
   brand, fuel). Leave out region and vehicle power, which did not pass BIC.
2. **Smooth bonus-malus so it never decreases.** The fitted 71-80 relativity (2.46) dips
   below 61-70 (2.64), inside overlapping confidence intervals. Customers would not accept a
   rate that falls as their claims record gets worse.
3. **Credibility-weight the middle severity bands (21-70) towards 1.00.** Keep the loadings
   for the youngest and oldest drivers, which are stable between training and test data.
4. **Bonus-malus x age 41+ adjustment: optional, low priority.** It is supported by BIC and
   easy to explain, but the gain is small.
5. **Keep the GBM as a challenger, not the rating model.** It fits better but cannot be
   expressed as a factor table. Use it each review to find where the GLM is missing
   structure.

## 7. Implementation and monitoring

- Load the relativities into factor tables. Check that a sample of policies rated by the
  rating engine matches the model to the cent.
- Each quarter, track actual / predicted claim frequency and capped loss by band of each
  rating factor. Investigate any band outside 0.90 to 1.10 for two quarters in a row.
- Watch the bonus-malus mix. A shift towards higher levels changes the average premium even
  if no rates change.
- Refit the GBM at each review and re-run the double lift chart.

## 8. Limitations

- **Claim counts come from the severity file.** 9,116 policies (9,657 claims) recorded a
  claim count but no claim amount. The model counts only claims with an amount (26,405, not
  the 36,102 in `ClaimNb`). Modelling `ClaimNb` would raise the claim count by 37% with no
  matching losses, so frequency x severity would overstate cost.
- **Large-loss cap sensitivity.** The 100,000 cap removes 17.7% of total loss. A 200,000 cap
  would remove 12.7%. A higher cap leaves more large-loss noise in the severity model, but
  less loss has to be spread back as a flat load.
- **The large-loss load cannot be validated here.** The load (1.2928) was calculated from
  training claims only, so no test information was used. The three largest claims (4.08m,
  1.40m and 1.30m) all fell in the training set, and the test set alone implies 1.0287. On
  all losses, actual / predicted is 0.770. Claims this large are too rare for a 30% sample to
  confirm the load, so it should be set from several years of claims or a large-loss study.
- **Severity was re-checked after a test-set look.** Cross-validation was added after an
  early test check. The final choice was made on training data only, and this is disclosed.
- **Scope.** The data covers one year of French business, with no claims inflation, trend,
  reinsurance or expenses. Results should not be applied to any other market or period.
