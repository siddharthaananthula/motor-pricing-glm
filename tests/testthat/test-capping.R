test_that("exposure is capped at 1 year", {
  expect_equal(cap_exposure(c(0.0027, 0.5, 1, 1.5, 2.01)), c(0.0027, 0.5, 1, 1, 1))
})

test_that("claim count is capped at 4", {
  expect_equal(cap_claim_nb(c(0, 1, 4, 5, 16)), c(0, 1, 4, 4, 4))
})

test_that("claim amounts are capped at 100,000 per claim", {
  expect_equal(LARGE_LOSS_CAP, 100000)
  expect_equal(cap_claim_amt(c(1, 1172, 99999.99, 100000, 100000.01, 4075400.56)),
               c(1, 1172, 99999.99, 100000, 100000, 100000))
})

test_that("processed data obeys the capping rules", {
  skip_if_not(file.exists(proj_file("data", "processed", "policies.rds")), "run R/02_prepare_data.R first")
  pol <- readRDS(proj_file("data", "processed", "policies.rds"))
  cl  <- readRDS(proj_file("data", "processed", "claims.rds"))
  expect_true(all(pol$exposure > 0 & pol$exposure <= 1))
  expect_true(all(pol$claim_nb >= 0 & pol$claim_nb <= 4))
  expect_true(all(cl$amount_capped <= 100000))
  expect_equal(sum(pol$loss_capped), sum(cl$amount_capped))
  # Claim count equals the number of claim rows kept for each policy.
  n_rows <- table(cl$IDpol)
  expect_equal(as.integer(n_rows), pol$claim_nb[match(as.numeric(names(n_rows)), pol$IDpol)])
  expect_equal(sum(pol$claim_nb), nrow(cl))
  # Every policy is in exactly one side of the split, roughly 70/30.
  expect_setequal(unique(pol$split), c("train", "test"))
  expect_equal(mean(pol$split == "train"), 0.7, tolerance = 0.01)
})
