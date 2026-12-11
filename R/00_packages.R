# Loads the packages used across the pipeline and checks versions.
# Run once after renv::restore() to confirm the environment is ready.

# Declared here so renv::snapshot() records them in renv.lock (never executed).
if (FALSE) {
  library(dplyr); library(tidyr); library(readr); library(ggplot2)
  library(purrr); library(forcats); library(broom); library(testthat)
  library(xgboost); library(rmarkdown); library(knitr); library(farff)
}

required <- c(
  dplyr = "1.1.0", tidyr = "1.3.0", readr = "2.1.0", ggplot2 = "3.5.0",
  purrr = "1.0.0", forcats = "1.0.0", broom = "1.0.5", testthat = "3.2.0",
  xgboost = "3.0.0", rmarkdown = "2.25", knitr = "1.45", farff = "1.1.0"
)

check_packages <- function(req = required) {
  out <- data.frame(
    package   = names(req),
    minimum   = unname(req),
    installed = vapply(names(req), function(p) {
      if (requireNamespace(p, quietly = TRUE)) as.character(packageVersion(p)) else NA_character_
    }, character(1)),
    stringsAsFactors = FALSE
  )
  out$ok <- !is.na(out$installed) &
    mapply(function(i, m) !is.na(i) && package_version(i) >= package_version(m),
           out$installed, out$minimum)
  out
}

if (sys.nframe() == 0L) {
  res <- check_packages()
  print(res, row.names = FALSE)
  cat("\nR:", R.version.string, "\n")
  cat("pandoc available:", rmarkdown::pandoc_available(), "\n")
  if (!all(res$ok)) stop("Some packages are missing or too old. Run renv::restore().")
  cat("All packages OK.\n")
}
