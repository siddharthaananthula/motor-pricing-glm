test_that("driver age bands are right-closed and cover all ages", {
  b <- band_driv_age(c(18, 20, 21, 25, 26, 40, 41, 50, 70, 71, 100))
  expect_equal(as.character(b),
               c("18-20", "18-20", "21-25", "21-25", "26-30", "31-40", "41-50", "41-50", "61-70", "71+", "71+"))
  expect_equal(nlevels(b), 8)
})

test_that("vehicle age bands", {
  expect_equal(as.character(band_veh_age(c(0, 1, 2, 3, 10, 11, 20, 21, 100))),
               c("0", "1-2", "1-2", "3-5", "6-10", "11-15", "16-20", "21+", "21+"))
})

test_that("bonus-malus bands", {
  expect_equal(as.character(band_bonus_malus(c(50, 51, 60, 61, 100, 101, 230))),
               c("50", "51-60", "51-60", "61-70", "91-100", "101+", "101+"))
})

test_that("density bands", {
  expect_equal(as.character(band_density(c(1, 50, 51, 200, 201, 5000, 5001, 27000))),
               c("1-50", "1-50", "51-200", "51-200", "201-500", "2501-5000", "5001+", "5001+"))
})

test_that("vehicle power groups 12 and above together", {
  expect_equal(as.character(band_veh_power(c(4, 11, 12, 15))), c("4", "11", "12+", "12+"))
  expect_equal(nlevels(band_veh_power(4)), 9)
})

test_that("severity driver-age bands", {
  expect_equal(as.character(band_driv_age_sev(c(18, 20, 21, 70, 71))),
               c("18-20", "18-20", "21-70", "21-70", "71+"))
})

test_that("banding keeps missing values missing", {
  expect_true(is.na(band_driv_age(NA_real_)))
})

test_that("base level is the level with most exposure", {
  f <- factor(c("a", "b", "b", "c"))
  expect_equal(levels(relevel_by_exposure(f, c(5, 1, 1, 3)))[1], "a")
  expect_equal(levels(relevel_by_exposure(f, c(1, 3, 3, 2)))[1], "b")
})

test_that("levels sort in natural order", {
  expect_equal(natural_order(c("51-60", "101+", "18-20", "50")), c("18-20", "50", "51-60", "101+"))
  expect_equal(natural_order(c("B12", "B2", "B1")), c("B1", "B2", "B12"))
})
