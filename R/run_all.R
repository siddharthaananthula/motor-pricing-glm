# Runs the full pipeline in order, each step in a fresh R session, then the tests.
# Usage (from the project folder): Rscript R/run_all.R
steps <- c("R/01_download_data.R", "R/02_prepare_data.R", "R/03_frequency_glm.R",
           "R/04_severity_risk_premium.R", "R/05_gbm_challenger.R")
rscript <- file.path(R.home("bin"), "Rscript")
dir.create("outputs/logs", recursive = TRUE, showWarnings = FALSE)
for (s in steps) {
  log <- file.path("outputs/logs", paste0(tools::file_path_sans_ext(basename(s)), ".log"))
  message(format(Sys.time(), "%H:%M:%S"), "  ", s)
  status <- system2(rscript, s, stdout = log, stderr = log)
  if (status != 0) stop(s, " failed; see ", log)
}
message(format(Sys.time(), "%H:%M:%S"), "  tests")
res <- as.data.frame(testthat::test_dir("tests/testthat", reporter = "summary", stop_on_failure = TRUE))
message("Tests passed: ", sum(res$passed), ", failed: ", sum(res$failed))
