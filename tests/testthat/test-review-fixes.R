## Regression tests for the defects found in the external review of the
## accompanying article (0.2.0). Each test fails on the pre-0.2.0 code.

test_that("the data loss is a single term by default (the 4.2 cm split is gone)", {
  data(swrc_example)
  d  <- prepare_swrc_data(swrc_example[1:400, ], depth_col = "depth")
  x  <- c("clay", "silt", "soc")
  sc <- fit_minmax(d, x)
  m  <- suppressMessages(make_obs_matrices(d, x, sc, K = 8L))
  ## pre-0.2.0: every observation got w_dry because h > 4.2 cm always
  expect_true(all(m$w == 1))
  ## an explicit split in centimetres still separates the two ends
  m2 <- suppressMessages(make_obs_matrices(d, x, sc, K = 8L, wet_split_cm = 10^4.2,
                                           w_wet = 1, w_dry = 5))
  h  <- as.numeric(d$matric_head)[attr(m2, "rows_kept")]
  expect_equal(m2$w, ifelse(h <= 10^4.2, 1, 5))
})

test_that("collocation covariates are real soils: texture sums to 100", {
  set.seed(1)
  df <- data.frame(sand = runif(50, 0, 60))
  df$clay <- runif(50, 0, 100 - df$sand)
  df$silt <- 100 - df$sand - df$clay
  rs <- build_residual_sets(df, c("sand", "silt", "clay"),
                            S1 = 200L, S2 = 50L, S3 = 50L, S4 = 50L)
  for (s in rs)
    expect_equal(rowSums(s[, c("sand", "silt", "clay")]), rep(100, nrow(s)),
                 tolerance = 1e-8)
  ## the pre-0.2.0 behaviour remains available, and breaks closure
  ru <- build_residual_sets(df, c("sand", "silt", "clay"),
                            S1 = 200L, S2 = 0L, S3 = 0L, S4 = 0L,
                            covariates = "uniform")
  expect_gt(max(abs(rowSums(ru$set1[, c("sand", "silt", "clay")]) - 100)), 1)
})

test_that("S1 sees a change of slope at a knot (TensorFlow)", {
  skip_if_not(reticulate::py_module_available("tensorflow"))
  tf <- tensorflow::tf
  K  <- 16L
  ## a toy theta_model: piecewise-linear in pF with ONE kink inside the dry
  ## range, linear everywhere else. The autodiff second derivative of this
  ## is zero almost everywhere; the discrete operator must not be.
  kink <- (6.4 - (-2)) / 9.6
  toy <- function(inputs, training = TRUE) {
    pf <- inputs[[2]]
    th <- 0.4 - 0.05 * pf * 9.6 - 0.10 * tf$nn$relu(pf - kink) * 9.6
    tf$concat(list(th, th), axis = 1L)
  }
  X  <- array(runif(10 * K * 2), c(10L, K, 2L))
  rt <- list(set1 = list(Xseq = tf$constant(X, "float32"),
                         pf = tf$constant(matrix(runif(10), ncol = 1), "float32")),
             set2 = list(Xseq = tf$zeros(c(0L, K, 2L)), pf = tf$zeros(c(0L, 1L))),
             set3 = list(Xseq = tf$zeros(c(0L, K, 2L)), pf = tf$zeros(c(0L, 1L))),
             set4 = list(Xseq = tf$zeros(c(0L, K, 2L)), pf = tf$zeros(c(0L, 1L))))
  L <- compute_physics_loss(toy, rt)
  expect_gt(as.numeric(L$L_lin), 1e-3)

  ## and a curve that IS linear across the dry range scores zero
  lin <- function(inputs, training = TRUE) {
    th <- 0.4 - 0.05 * inputs[[2]] * 9.6
    tf$concat(list(th, th), axis = 1L)
  }
  expect_lt(as.numeric(compute_physics_loss(lin, rt)$L_lin), 1e-5)
})

test_that("S1 compares knots of one curve, not of different dropout masks", {
  skip_if_not(reticulate::py_module_available("tensorflow"))
  skip_on_cran()
  tf <- tensorflow::tf
  K  <- 64L
  tensorflow::set_random_seed(2026L)
  net <- build_swrc_model(n_covariates = 5L, K = K, dropout = 0.10,
                          monotone = TRUE)$theta_model
  ## weights chosen so that, for ONE realisation of the network, the curve is
  ## exactly linear in pF: constant positive integrand, intercept taken from a
  ## channel after the second dropout (the controlled test of the reviewer)
  setw <- function(name, bias = 0, first = FALSE) {
    l <- net$get_layer(name = name); w <- l$get_weights()
    k <- w[[1]] * 0; if (first) k[1, 1] <- 1
    l$set_weights(list(k, w[[2]] * 0 + bias))
  }
  setw("conv1"); setw("conv2", bias = 1); setw("slope_raw")
  setw("theta_s", bias = -1, first = TRUE)
  empty <- function(n) list(Xseq = tf$zeros(as.integer(c(n, K, 6L))),
                            pf = tf$zeros(as.integer(c(n, 1L))))
  rt <- list(set1 = empty(72L), set2 = empty(0L), set3 = empty(0L), set4 = empty(0L))
  s1 <- function(...) as.numeric(compute_physics_loss(net, rt, ...)$L_lin)
  ## default (0.2.1): training mode, still ~0 for a linear curve
  expect_lt(max(replicate(5L, s1(training = TRUE))), 1e-4)
  ## 0.2.0 behaviour, kept behind s1_dropout = TRUE: mask noise is penalised
  expect_gt(stats::median(replicate(5L, s1(training = TRUE, s1_dropout = TRUE))), 0.1)
})
