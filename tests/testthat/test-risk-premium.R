test_that("risk premium is frequency x severity x exposure", {
  expect_equal(risk_premium(0.1, 2000), 200)
  expect_equal(risk_premium(0.1, 2000, exposure = 0.5), 100)
  expect_equal(risk_premium(c(0.05, 0.2), c(1000, 1500), c(1, 0.25)), c(50, 75))
  expect_equal(risk_premium(0, 5000), 0)
})

test_that("risk premium rejects negative inputs", {
  expect_error(risk_premium(-0.1, 2000))
  expect_error(risk_premium(0.1, -1))
  expect_error(risk_premium(0.1, 2000, -1))
})

test_that("test-set risk premium reconciles with its parts", {
  skip_if_not(file.exists(proj_file("data", "processed", "test_predictions.rds")), "run R/04 first")
  tp  <- readRDS(proj_file("data", "processed", "test_predictions.rds"))
  sev <- readRDS(proj_file("data", "processed", "sev_glm.rds"))
  expect_equal(tp$rp_capped_rate, tp$freq_rate * tp$sev_pred)
  expect_equal(tp$rp_rate, tp$rp_capped_rate * sev$large_loss_load)
  expect_true(all(tp$rp_rate > 0))
})

test_that("Poisson deviance and Gini behave as expected", {
  expect_equal(poisson_deviance(c(1, 2, 3), c(1, 2, 3)), 0)
  expect_equal(poisson_deviance(c(0, 0), c(0.5, 0.5)), 2)
  expect_error(poisson_deviance(1, 0))
  expect_equal(gini_exposure(c(0, 1, 0, 1), rep(0.1, 4), rep(1, 4)), 0)
  # A model that ranks the claiming policies highest has a positive Gini.
  expect_gt(gini_exposure(c(0, 0, 1, 1), c(0.01, 0.02, 0.3, 0.4), rep(1, 4)), 0)
})
