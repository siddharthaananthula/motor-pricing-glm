# Downloads freMTPL2freq and freMTPL2sev from OpenML (datasets 41214 and 41215)
# and checks each file against the MD5 checksum OpenML publishes.
#
# Source: OpenML, uploaded from CASdatasets (Dutang and Charpentier, 2018).
# OpenML labels the data CC0; the upstream CASdatasets package is GPL (>= 2).
# Because the two disagree, the data is not committed to this repository.

dir.create("data/raw", recursive = TRUE, showWarnings = FALSE)

files <- data.frame(
  name = c("freMTPL2freq", "freMTPL2sev"),
  url  = c("https://openml.org/data/v1/download/20649148/freMTPL2freq.arff",
           "https://openml.org/data/v1/download/20649149/freMTPL2sev.arff"),
  md5  = c("f8875568bf0ca622929105197e2db613",
           "24cc74449e3931cb1aad0d43a12e7a6e"),
  stringsAsFactors = FALSE
)

options(timeout = max(600, getOption("timeout")))

for (i in seq_len(nrow(files))) {
  dest <- file.path("data/raw", paste0(files$name[i], ".arff"))
  if (file.exists(dest) && unname(tools::md5sum(dest)) == files$md5[i]) {
    message(files$name[i], ": already downloaded, checksum OK")
    next
  }
  message(files$name[i], ": downloading")
  download.file(files$url[i], dest, mode = "wb", quiet = TRUE)
  got <- unname(tools::md5sum(dest))
  if (got != files$md5[i]) {
    stop(files$name[i], ": MD5 mismatch (expected ", files$md5[i], ", got ", got, ")")
  }
  message(files$name[i], ": checksum OK (", round(file.size(dest) / 1e6, 1), " MB)")
}
