# Data notes

All numbers below come from `outputs/tables/data_quality_summary.csv`, written by
`R/02_prepare_data.R`.

## Source and licence

| | freMTPL2freq | freMTPL2sev |
|---|---|---|
| OpenML dataset | [41214](https://www.openml.org/d/41214) | [41215](https://www.openml.org/d/41215) |
| Rows | 678,013 policies | 26,639 claims |
| OpenML licence label | CC0 | CC0 |
| Upstream source | CASdatasets (Dutang and Charpentier, 2018), GPL (>= 2) | same |

The two licence labels disagree, so the data is **not committed**. `R/01_download_data.R`
downloads both ARFF files from OpenML (no login) and checks them against OpenML's published
MD5 checksums.

The data is French motor third-party liability business observed over one year. It
contains no expense, commission or premium information.

## Raw data quality

- No missing values and no duplicate policy IDs.
- Total exposure 358,499.4 years. 1,224 policies have exposure above 1 year (maximum 2.01).
- 36,102 claims according to `ClaimNb`; total claim amount 60,697,931.

## Decisions

### 1. Reconcile claim counts with claim amounts

- 195 severity rows (788,714 of loss) belong to policies that are not in the policy
  file. **Dropped.**
- 9,116 policies (9,657 claims, 27% of all `ClaimNb`) have a claim count but no claim
  amount. If frequency is modelled on `ClaimNb` and severity on the amounts, frequency x
  severity would overstate actual loss by roughly a third. **The claim count is recounted
  from the severity file**, so a claim means "a claim with a recorded amount". The
  frequency model therefore predicts claims that cost money, which is what the risk premium
  needs.

### 2. Exposure cap at 1 year

The data covers one accounting year, so exposure above 1 year is likely a recording
error. Capping removes 139.3 years (0.04% of exposure).

### 3. Claim count cap at 4 per policy

8 policies have more than 4 claims (up to 16, often on very short exposure), which looks
like a data problem rather than real risk. Capped at 4, keeping each policy's 4 largest
claims (39 claim rows removed).

### 4. Large-loss cap at 100,000 per claim

The severity distribution is extremely heavy-tailed: the median claim is 1,172, the 99th
percentile 16,505, and the largest single claim 4,075,401.

| Threshold | Claims above | Share of loss removed |
|---|---|---|
| 50,000 | 89 | 22.6% |
| **100,000** | **41 (0.155% of claims)** | **17.7%** |
| 200,000 | 21 | 12.7% |

(The 50,000 and 200,000 rows come from the profiling step on the raw severity file; the
100,000 row is measured after the clean-up above.)

A handful of claims at 100,000 would otherwise dominate the severity GLM. Capped claims keep
their capped amount. The removed excess (10,607,020) is spread back across all policies as a
flat **large-loss load** (total loss / capped loss), so the overall risk premium allows for
large claims. This is part of the expected claims cost, not an expense or profit loading.
Over the whole data set the load is 1.2153. **The model uses 1.2928, calculated from
training claims only**, so no test information is used (`outputs/tables/large_loss_load.csv`).
Test claims alone give 1.0287. The difference shows how much the load depends on a few very
large claims: the three largest (4.08m, 1.40m and 1.30m) all fell in the training set.

### 5. Fixed claim amounts

Many claims share identical amounts (1,204 appears 4,792 times; 1,128.12 appears 3,055
times). These look like fixed-amount settlements between insurers. They are kept, but they
limit how much a severity model can separate risks.

### 6. Banding of continuous factors

Breaks were chosen from one-way frequency tables: wide enough for stable exposure in each
band, narrow enough to keep the shape. The base level of every factor is the level with the
most exposure.

| Factor | Bands | Base |
|---|---|---|
| Driver age | 18-20, 21-25, 26-30, 31-40, 41-50, 51-60, 61-70, 71+ | 41-50 |
| Vehicle age | 0, 1-2, 3-5, 6-10, 11-15, 16-20, 21+ | 6-10 |
| Bonus-malus | 50, 51-60, 61-70, 71-80, 81-90, 91-100, 101+ | 50 |
| Density (people per km²) | 1-50, 51-200, 201-500, 501-1000, 1001-2500, 2501-5000, 5001+ | 51-200 |
| Vehicle power | 4 to 11, 12+ | 6 |

`Area` is a coarser banding of density (A is 50 or less, F is above 10,000), so the two
won't go into the GLM together.

## Train/test split

Random 70/30 split by policy, seed 2026. All claims of a policy go to the same side.

| | Policies | Exposure | Claims | Frequency | Mean capped severity |
|---|---|---|---|---|---|
| Train | 474,227 | 250,553.2 | 18,510 | 0.07388 | 1,880.5 |
| Test | 203,786 | 107,806.9 | 7,895 | 0.07323 | 1,830.5 |

After the clean-up the modelling data has 678,013 policies, 358,360.1 years of exposure,
26,405 claims (frequency 0.07368 per year) and a mean capped severity of 1,865.5.
