#' @title Training the CNN1D SWRC model
#' @name train
#' @description High-level and low-level functions for training the
#'   physics-informed CNN1D model, including the eager-mode train step
#'   and the main fitting loop with early stopping.
NULL

# ---------------------------------------------------------------------------
# Low-level: single train step (eager mode)
# ---------------------------------------------------------------------------

#' Create an eager-mode train step function
#'
#' Returns a closure that, when called with a mini-batch, computes the
#' combined data + physics loss and applies gradients.
#'
#' @param theta_model  Keras model returned by [build_swrc_model()]`$theta_model`.
#' @param optimizer    A Keras/TF optimizer (e.g. `tf$keras$optimizers$Adam`).
#' @param lambda_wet   Weight for wet-end data loss (default `1.0`).
#' @param lambda_dry   Weight for dry-end data loss (default `10.0`).
#' @param wet_split_cm Matric head threshold, in centimetres, separating
#'   wet from dry observations, or `NULL` (default) for a single data term
#'   with every observation weighted equally. Before 0.2.0 the default was
#'   `4.2`, read as 4.2 cm (pF 0.62), which put every measured point on the
#'   dry side; a split at pF 4.2 is `10^4.2` cm.
#' @param lambda3      S1 linearity weight (default `1.0`).
#' @param lambda4      S2 non-negativity weight (default `1000.0`).
#' @param lambda5      S3 non-positivity weight (default `1000.0`).
#' @param lambda6      S4 saturation weight (default `1.0`).
#' @param s3_form      Form of the S3 dry-end residual, `"inequality"`
#'   (default, as published) or `"equality"`; see [compute_physics_loss()].
#' @param compile      If `TRUE` (default), the step is wrapped in
#'   [tensorflow::tf_function()]. The returned function takes the collocation
#'   tensors (output of [residual_to_tensors()] for `set1` - `set4`) as its
#'   fifth argument, `res_tensors`, so they can be redrawn without retracing.
#' @param pf_left      Left boundary of pF domain (default `-2`).
#' @param pf_right     Right boundary of pF domain (default `7.6`).
#' @param s1_dropout   Evaluate S1 with dropout on (`TRUE`, the 0.2.0
#'   behaviour) or off (`FALSE`, default). See [compute_physics_loss()].
#' @param pF_lin_min,pF_lin_max pF range over which S1 enforces dry-end
#'   linearity (defaults `5.0`, `7.6`).
#'
#' @return A function `f(Xseq, pf_norm_obs, y, sw)` that performs one
#'   gradient step and returns a named list of loss scalars.
#'
#' @keywords internal
make_train_step <- function(theta_model, optimizer,
                            lambda_wet   = 1.0,
                            lambda_dry   = 10.0,
                            wet_split_cm = NULL,
                            lambda3      = 1.0,
                            lambda4      = 1000.0,
                            lambda5      = 1000.0,
                            lambda6      = 1.0,
                            s3_form      = c("inequality", "equality"),
                            pf_left      = -2.0,
                            pf_right     =  7.6,
                            pF_lin_min   = 5.0,
                            pF_lin_max   = 7.6,
                            s1_dropout   = FALSE,
                            compile      = TRUE) {
  tf      <- tensorflow::tf
  s3_form <- match.arg(s3_form)
  ## NULL: a single data term, every observation weighted equally. A
  ## threshold is in centimetres of head; the pre-0.2.0 default of 4.2 cm
  ## (pF 0.62) sent every measured point to the dry term.
  single  <- is.null(wet_split_cm)

  pf_left_tf  <- tf$constant(as.numeric(pf_left),  tf$float32)
  pf_right_tf <- tf$constant(as.numeric(pf_right), tf$float32)
  pf_wet_tf   <- if (single) NULL else
    tf$constant(log10(as.numeric(wet_split_cm)), tf$float32)
  lam_w <- tf$constant(as.numeric(lambda_wet), tf$float32)
  lam_d <- tf$constant(as.numeric(lambda_dry), tf$float32)

  step <- function(Xseq, pf_norm_obs, y, sw, res_tensors) {
    theta_true <- y[, 1L, drop = FALSE]
    swv        <- tf$reshape(tf$cast(sw, tf$float32), shape = c(-1L, 1L))
    pf_real    <- pf_left_tf + pf_norm_obs * (pf_right_tf - pf_left_tf)
    wet_mask   <- if (single) NULL else tf$cast(pf_real <= pf_wet_tf, tf$float32)
    dry_mask   <- if (single) NULL else 1.0 - wet_mask

    with(tf$GradientTape() %as% tape, {
      pred      <- theta_model(list(Xseq, pf_norm_obs), training = TRUE)
      theta_hat <- pred[, 1L, drop = FALSE]
      err2      <- tf$square(theta_true - theta_hat)

      if (single) {
        L_data <- tf$reduce_sum(err2 * swv) / (tf$reduce_sum(swv) + 1e-6)
      } else {
      wet_sum <- tf$reduce_sum(wet_mask * swv)
      dry_sum <- tf$reduce_sum(dry_mask * swv)

      L_wet <- tf$where(
        wet_sum > 0,
        tf$reduce_sum(err2 * wet_mask * swv) / (wet_sum + 1e-6),
        tf$constant(0.0, tf$float32)
      )
      L_dry <- tf$where(
        dry_sum > 0,
        tf$reduce_sum(err2 * dry_mask * swv) / (dry_sum + 1e-6),
        tf$constant(0.0, tf$float32)
      )
      L_data <- lam_w * L_wet + lam_d * L_dry
      }

      phys <- compute_physics_loss(
        theta_model = theta_model,
        res_tensors = res_tensors,
        lambda3     = lambda3,
        lambda4     = lambda4,
        lambda5     = lambda5,
        lambda6     = lambda6,
        s3_form     = s3_form,
        pf_left     = pf_left,
        pf_right    = pf_right,
        training    = TRUE,
        pF_lin_min  = pF_lin_min,
        pF_lin_max  = pF_lin_max,
        s1_dropout  = s1_dropout
      )
      loss <- L_data + phys$L_phys
    })

    grads <- tape$gradient(loss, theta_model$trainable_variables)
    optimizer$apply_gradients(
      Map(function(g, v) reticulate::tuple(g, v),
          grads, theta_model$trainable_variables)
    )

    list(
      loss   = loss,
      L_data = L_data,
      L_phys = phys$L_phys,
      L_lin  = phys$L_lin,
      L_pos  = phys$L_pos,
      L_neg  = phys$L_neg,
      L_sat  = phys$L_sat
    )
  }

  ## Compiled, the step is one TensorFlow graph call per batch. Eager, every
  ## operation is a separate R -> Python -> TensorFlow round trip, which made
  ## a physics fit take ~3 min per epoch on one core before 0.2.0. The
  ## collocation tensors are an ARGUMENT, not captured constants, so drawing
  ## new points each epoch (same shapes) reuses the traced graph instead of
  ## recompiling it.
  if (isTRUE(compile)) tensorflow::tf_function(step) else step
}

# ---------------------------------------------------------------------------
# High-level: fit_swrc
# ---------------------------------------------------------------------------

#' Fit a physics-informed CNN1D SWRC model
#'
#' The main user-facing function for training.  Given prepared training and
#' (optionally) validation data, it builds the model, creates physics
#' residual sets, runs the training loop with early stopping, and returns
#' a fitted object for prediction and evaluation.
#'
#' @param train_df     Data frame for training (output of
#'   [prepare_swrc_data()]).
#' @param x_inputs     Character vector of covariate column names.
#' @param val_df       Optional validation data frame (same structure as
#'   `train_df`). If `NULL`, early stopping is skipped.
#' @param hidden       Integer vector of length 2: Conv1D filter counts
#'   (default `c(128L, 64L)`).
#' @param dropout      Dropout rate (default `0.10`).
#' @param lr           Learning rate for the Adam optimizer (default `1e-3`).
#' @param epochs       Maximum number of epochs (default `80`).
#' @param batch_size   Mini-batch size (default `256`).
#' @param patience     Early-stopping patience in multiples of 5 epochs
#'   (default `5`).
#' @param K            Number of knot points (default `64L`).
#' @param monotone     Logical scalar. Passed to [build_swrc_model()]. `TRUE`
#'   (default) uses the monotone integral head, which guarantees
#'   \eqn{\partial \theta / \partial pF \le 0}; `FALSE` fits the same
#'   backbone with a free output head, as an ablation control. It is not a
#'   modelling recommendation, and `predict_theta_s()` refuses to run on a
#'   model fitted with `FALSE`, because \eqn{\theta_s} is then not
#'   identified.
#' @param lambdas      Named list of loss weights; use [norouzi_lambdas()]
#'   to generate (default: `norouzi_lambdas("norouzi")`).
#' @param S1,S2,S3,S4 Residual set sizes (defaults: 1500, 500, 500, 1500).
#' @param pF_lin_min   Lower pF for S1 linearity constraint (default `5.0`).
#' @param pF_lin_max   Upper pF for S1 linearity constraint (default `7.6`).
#' @param s1_dropout   If `FALSE` (default), S1 is computed with dropout
#'   off, so each second difference compares knots of one and the same curve.
#'   `TRUE` reproduces 0.2.0, where every knot drew its own dropout mask.
#' @param pF0_pos      pF threshold for S2 (default `6.2`).
#' @param pF1_neg      pF threshold for S3 (default `7.6`).
#' @param pF_sat_min   Lower pF for S4 (default `-2.0`).
#' @param pF_sat_max   Upper pF for S4 (default `-0.3`).
#' @param s3_form      Form of the S3 dry-end residual, `"inequality"`
#'   (default, reproducing Norouzi et al. 2025) or `"equality"`, which pins
#'   theta(pF1) at zero instead of merely bounding it above. See
#'   [compute_physics_loss()] for why the two differ in their consequences.
#' @param wet_split_cm Matric head threshold, in centimetres, separating
#'   wet from dry observations, or `NULL` (default) for a single data term
#'   with every observation weighted equally. Before 0.2.0 the default was
#'   `4.2`, read as 4.2 cm (pF 0.62), which put every measured point on the
#'   dry side; a split at pF 4.2 is `10^4.2` cm.
#' @param w_wet        Per-observation sample weight for wet observations
#'   (default `1.0`). Note that this is a *second* wet/dry weighting: it is
#'   applied to each observation inside the data loss, which `lambdas`
#'   already weights by term through `lambda_wet` and `lambda_dry`. Both
#'   split the data at the same `wet_split_cm`, so the two multiply.
#'   Leaving these at `1.0` and changing `lambdas` is the published
#'   behaviour; setting `w_dry = 10` on top of `lambda_dry = 10` weights the
#'   dry end a hundredfold, not tenfold.
#' @param w_dry        Per-observation sample weight for dry observations
#'   (default `1.0`). See `w_wet`.
#' @param pf_left      Left pF domain boundary (default `-2.0`).
#' @param pf_right     Right pF domain boundary (default `7.6`).
#' @param seed         Random seed (default `123`).
#' @param verbose      Logical; print progress (default `TRUE`).
#' @param free_head    Output head when `monotone = FALSE`: `"sigmoid"`
#'   (default) or `"integral"`, the monotone construction without the sign
#'   constraint. See [build_swrc_model()].
#' @param resample_colloc Logical. Redraw the physics collocation points at
#'   every epoch (default `TRUE`); `FALSE` draws them once, as before 0.2.0.
#' @param colloc_covariates How collocation covariates are drawn: `"rows"`
#'   (default) resamples real training rows, preserving texture closure and
#'   covariate structure; `"uniform"` draws each covariate independently
#'   over its range, as before 0.2.0.
#'
#' @param compile  If `TRUE` (default), each training step runs as one
#'   compiled TensorFlow graph ([tensorflow::tf_function()]); `FALSE` runs it
#'   eagerly, which is several times slower and only useful for debugging.
#' @return An S3 object of class `swrc_fit`, a named list containing:
#'   \describe{
#'     \item{`theta_model`}{The fitted Keras model.}
#'     \item{`param_model`}{The theta_s extractor model.}
#'     \item{`monotone`}{Whether the monotone integral head was used.}
#'     \item{`hidden`,`dropout`}{Architecture settings, kept so that
#'       [save_swrc_model()] can rebuild the identical graph.}
#'     \item{`x_inputs`}{Covariate names used.}
#'     \item{`scaler`}{Fitted min-max scaler.}
#'     \item{`K`}{Number of knot points.}
#'     \item{`dk`}{Knot spacing.}
#'     \item{`knot_grid`}{Knot positions in \[0, 1\].}
#'     \item{`pf_left`,`pf_right`}{pF domain boundaries.}
#'     \item{`theta_factor`}{Unit multiplier for theta.}
#'     \item{`best_epoch`}{Epoch at which validation loss was minimised.}
#'     \item{`lambdas`}{Loss weights used during training.}
#'     \item{`history`}{Data frame of per-epoch training/validation losses.}
#'   }
#'
#' @examples
#' \donttest{
#' if (reticulate::py_module_available("tensorflow")) {
#'   # Deliberately small and fast: 20 pedons, K = 16, 50 collocation
#'   # points per residual set, 2 epochs. These settings demonstrate the
#'   # interface and fit nothing worth using; the vignette has a realistic
#'   # configuration.
#'   d  <- prepare_swrc_data(swrc_example, depth_col = "depth")
#'   d  <- d[d$PEDON_ID %in% utils::head(unique(d$PEDON_ID), 20L), ]
#'   x  <- c("clay", "silt", "bd_gcm3", "soc", "Depth_num")
#'   SM <- list(K = 16L, S1 = 50L, S2 = 50L, S3 = 50L, S4 = 50L,
#'              epochs = 2L, verbose = FALSE)
#'
#'   # Published configuration: monotone head, inequality S3.
#'   fit <- do.call(fit_swrc, c(list(train_df = d, x_inputs = x), SM))
#'   fit
#'
#'   # S3 as an equality instead. The published inequality is satisfied by
#'   # any non-positive value, so under a decreasing curve it drives the
#'   # whole dry end below zero and collides with S2; the equality pins
#'   # theta(pF 7.6) at zero and removes that conflict.
#'   eq <- do.call(fit_swrc,
#'                 c(list(train_df = d, x_inputs = x,
#'                        s3_form = "equality"), SM))
#'
#'   # Ablation control: same backbone, free output head. Use it to measure
#'   # what the monotone architecture contributes; it is not a modelling
#'   # recommendation, and theta_s is not identified in such a fit.
#'   free <- do.call(fit_swrc,
#'                   c(list(train_df = d, x_inputs = x,
#'                          monotone = FALSE), SM))
#' }
#' }
#'
#' @export
fit_swrc <- function(train_df,
                     x_inputs,
                     val_df       = NULL,
                     hidden       = c(128L, 64L),
                     dropout      = 0.10,
                     lr           = 1e-3,
                     epochs       = 80L,
                     batch_size   = 256L,
                     patience     = 5L,
                     K            = 64L,
                     monotone     = TRUE,
                     lambdas      = norouzi_lambdas("norouzi"),
                     S1 = 1500L, S2 = 500L, S3 = 500L, S4 = 1500L,
                     pF_lin_min   = 5.0,  pF_lin_max = 7.6,
                     s1_dropout   = FALSE,
                     pF0_pos      = 6.2,  pF1_neg    = 7.6,
                     pF_sat_min   = -2.0, pF_sat_max = -0.3,
                     s3_form      = c("inequality", "equality"),
                     wet_split_cm = NULL,
                     w_wet        = 1.0,
                     w_dry        = 1.0,
                     pf_left      = -2.0,
                     pf_right     =  7.6,
                     seed         = 123L,
                     verbose      = TRUE,
                     free_head    = c("sigmoid", "integral"),
                     resample_colloc   = TRUE,
                     colloc_covariates = c("rows", "uniform"),
                     compile      = TRUE) {
  free_head         <- match.arg(free_head)
  colloc_covariates <- match.arg(colloc_covariates)

  ## Validate before touching reticulate: `tensorflow::tf` initialises Python,
  ## so checking arguments first means a bad call is rejected with a useful
  ## message even where TensorFlow is absent.
  ##
  ## monotone gates the output head and is read back with isFALSE() by
  ## predict_theta_s(), print() and summary(). isFALSE() is FALSE for any
  ## non-logical value, so an unvalidated monotone would make those guards
  ## silently wrong.
  s3_form  <- match.arg(s3_form)
  x_inputs <- as.character(x_inputs)
  stopifnot(
    is.data.frame(train_df),
    length(x_inputs) >= 1L,
    is.null(val_df) || is.data.frame(val_df),
    is.logical(monotone), length(monotone) == 1L, !is.na(monotone),
    is.logical(resample_colloc), length(resample_colloc) == 1L,
    !is.na(resample_colloc),
    is.logical(s1_dropout), length(s1_dropout) == 1L, !is.na(s1_dropout)
  )

  set.seed(seed)
  tf <- tensorflow::tf

  # --- Fit scaler on training data ---
  scaler <- fit_minmax(train_df, x_inputs)

  # Theta factor (stored in attribute by prepare_swrc_data)
  theta_factor <- attr(train_df, "theta_factor")
  if (is.null(theta_factor)) theta_factor <- 1

  # --- Build observation matrices ---
  knot_grid <- seq(0, 1, length.out = K)
  tr <- make_obs_matrices(train_df, x_inputs, scaler,
                          K = K, knot_grid = knot_grid,
                          pf_left = pf_left, pf_right = pf_right,
                          wet_split_cm = wet_split_cm,
                          w_wet = w_wet, w_dry = w_dry)

  if (!is.null(val_df)) {
    dv <- make_obs_matrices(val_df, x_inputs, scaler,
                            K = K, knot_grid = knot_grid,
                            pf_left = pf_left, pf_right = pf_right,
                            wet_split_cm = wet_split_cm)
  }

  # --- Build model ---
  mods        <- build_swrc_model(n_covariates = length(x_inputs),
                                  hidden = hidden, dropout = dropout, K = K,
                                  monotone = monotone, free_head = free_head)
  theta_model <- mods$theta_model
  dk          <- mods$dk
  optimizer   <- tf$keras$optimizers$Adam(learning_rate = lr, clipnorm = 1.0)

  # --- Build physics residual sets ---
  train_raw <- as.data.frame(
    lapply(train_df[, x_inputs, drop = FALSE], as.numeric)
  )
  ## The collocation points are drawn afresh every epoch when
  ## resample_colloc = TRUE (the default from 0.2.0), so the residuals are
  ## enforced over the domain rather than at one fixed set of points the
  ## network can learn around. Before 0.2.0 they were drawn once, before the
  ## loop. The optimizer is created once and keeps its state across epochs.
  colloc_for <- function(ep_seed) {
    rs <- build_residual_sets(
      df_raw     = train_raw, x_inputs = x_inputs,
      S1 = S1, S2 = S2, S3 = S3, S4 = S4,
      pF_lin_min = pF_lin_min, pF_lin_max = pF_lin_max,
      pF0_pos    = pF0_pos,    pF1_neg    = pF1_neg,
      pF_sat_min = pF_sat_min, pF_sat_max = pF_sat_max,
      seed       = ep_seed,    covariates = colloc_covariates
    )
    lapply(rs[c("set1", "set2", "set3", "set4")], residual_to_tensors,
           scaler = scaler, K = K, knot_grid = knot_grid,
           pf_left = pf_left, pf_right = pf_right)
  }
  rt <- colloc_for(seed)
  train_step <- make_train_step(
      theta_model  = theta_model,
      optimizer    = optimizer,
      lambda_wet   = lambdas$lambda_wet,
      lambda_dry   = lambdas$lambda_dry,
      wet_split_cm = wet_split_cm,
      lambda3      = lambdas$lambda3,
      lambda4      = lambdas$lambda4,
      lambda5      = lambdas$lambda5,
      lambda6      = lambdas$lambda6,
      s3_form      = s3_form,
      pf_left      = pf_left,
      pf_right     = pf_right,
      pF_lin_min   = pF_lin_min,
      pF_lin_max   = pF_lin_max,
      s1_dropout   = s1_dropout,
      compile      = compile
    )

  # Convert training tensors
  Xtr  <- tf$constant(tr$Xseq, "float32")
  pftr <- tf$constant(tr$pf,   "float32")
  ytr  <- tf$constant(tr$y,    "float32")
  wtr  <- tf$constant(tr$w,    "float32")

  if (!is.null(val_df)) {
    Xdv  <- tf$constant(dv$Xseq, "float32")
    pfdv <- tf$constant(dv$pf,   "float32")
    ydv  <- tf$constant(dv$y,    "float32")
  }

  eval_val <- function() {
    if (is.null(val_df)) return(NA_real_)
    pred <- theta_model(list(Xdv, pfdv), training = FALSE)
    as.numeric(tf$reduce_mean(
      tf$square(ydv[, 1L, drop = FALSE] - pred[, 1L, drop = FALSE])
    )$numpy())
  }

  # --- Training loop ---
  n_tr   <- dim(tr$Xseq)[1L]
  steps  <- as.integer(ceiling(n_tr / batch_size))
  best_val <- Inf; best_ep <- 1L; wait <- 0L; best_w <- NULL
  history_rows <- list()

  for (ep in seq_len(epochs)) {
    if (resample_colloc && ep > 1L) rt <- colloc_for(seed + ep)
    idx <- sample.int(n_tr, n_tr, replace = FALSE)
    ep_loss <- 0; ep_data <- 0; ep_phys <- 0
    ep_terms <- c(L_lin = 0, L_pos = 0, L_neg = 0, L_sat = 0)

    for (s in seq_len(steps)) {
      lo <- (s - 1L) * batch_size + 1L
      hi <- min(s * batch_size, n_tr)
      bi  <- idx[lo:hi]
      out <- train_step(
        tf$gather(Xtr,  bi - 1L),
        tf$gather(pftr, bi - 1L),
        tf$gather(ytr,  bi - 1L),
        tf$gather(wtr,  bi - 1L),
        rt
      )
      ep_loss <- ep_loss + as.numeric(out$loss$numpy())
      ep_data <- ep_data + as.numeric(out$L_data$numpy())
      ep_phys <- ep_phys + as.numeric(out$L_phys$numpy())
      for (nm in names(ep_terms))
        ep_terms[[nm]] <- ep_terms[[nm]] + as.numeric(out[[nm]]$numpy())

      if (verbose && s %% 50L == 0L)
        message(sprintf(
          "  ep=%d step=%d/%d loss=%.5f data=%.5f phys=%.5f",
          ep, s, steps,
          as.numeric(out$loss$numpy()),
          as.numeric(out$L_data$numpy()),
          as.numeric(out$L_phys$numpy())
        ))
    }

    ## A non-finite epoch loss means the weights are already NaN: the data
    ## loss is a sum over each batch, so one bad value poisons every
    ## parameter in a single step and nothing downstream can recover. Before
    ## this check the loop ran to the last epoch, early stopping never fired
    ## (`NaN < Inf` is not TRUE, so no "best" weights were ever stored) and
    ## fit_swrc() returned a model that predicted NaN for every input while
    ## reporting nothing wrong. Stop loudly instead.
    if (!is.finite(ep_loss))
      rlang::abort(paste0(
        "Training diverged: the loss is not finite at epoch ", ep, ".\n",
        "Every weight is now NaN and the fit cannot be recovered. Usual causes:\n",
        "  * non-finite targets or covariates reaching the loss (make_obs_matrices() ",
        "drops rows with a missing covariate, head or theta_n -- check for other ",
        "non-finite values, e.g. an infinite matric_head);\n",
        "  * exploding gradients: lower `lr`, or lower the physics weights in ",
        "`lambdas` (lambda4 and lambda5 default to 1000)."
      ))

    # Validation every 5 epochs
    val_mse <- NA_real_
    if (ep %% 5L == 0L) {
      val_mse <- eval_val()
      if (verbose)
        message(sprintf("  EPOCH %d | val_mse=%.6f | best=%.6f",
                        ep, val_mse, best_val))
      if (!is.null(val_df) && is.finite(val_mse)) {
        if (val_mse < best_val) {
          best_val <- val_mse
          best_ep  <- ep
          wait     <- 0L
          best_w   <- theta_model$get_weights()
        } else {
          wait <- wait + 1L
        }
        if (wait >= patience) {
          if (verbose)
            message(sprintf("  Early stopping at epoch %d.", ep))
          break
        }
      }
    }

    history_rows[[ep]] <- data.frame(
      epoch   = ep,
      loss    = ep_loss / steps,
      L_data  = ep_data / steps,
      L_phys  = ep_phys / steps,
      ## unweighted physics terms, so a fit dominated by one of them shows
      L_lin   = ep_terms[["L_lin"]] / steps,
      L_pos   = ep_terms[["L_pos"]] / steps,
      L_neg   = ep_terms[["L_neg"]] / steps,
      L_sat   = ep_terms[["L_sat"]] / steps,
      val_mse = val_mse
    )
  }

  # Restore best weights
  if (!is.null(best_w)) theta_model$set_weights(best_w)
  history <- do.call(rbind, Filter(Negate(is.null), history_rows))

  structure(
    list(
      theta_model  = theta_model,
      param_model  = mods$param_model,
      monotone     = monotone,
      free_head    = free_head,
      hidden       = hidden,
      dropout      = dropout,
      x_inputs     = x_inputs,
      scaler       = scaler,
      K            = K,
      dk           = dk,
      knot_grid    = knot_grid,
      pf_left      = pf_left,
      pf_right     = pf_right,
      theta_factor = theta_factor,
      best_epoch   = best_ep,
      lambdas      = lambdas,
      s3_form      = s3_form,
      s1_dropout   = s1_dropout,
      wet_split_cm = wet_split_cm,
      resample_colloc   = resample_colloc,
      colloc_covariates = colloc_covariates,
      compile      = compile,
      history      = history
    ),
    class = "swrc_fit"
  )
}

#' Print method for swrc_fit
#' @param x An `swrc_fit` object.
#' @param ... Ignored.
#' @return Invisibly returns `x` (called for its side effect of printing a
#'   summary of the fitted model to the console).
#' @export
print.swrc_fit <- function(x, ...) {
  cat("CNN1D SWRC fit (Norouzi et al. 2025)\n")
  cat("  Head       :", if (isFALSE(x$monotone)) {
        if (identical(x$free_head, "integral"))
          "signed integral (ablation: no sign constraint)" else
          "free sigmoid (ablation; theta_s is NOT identified)"
      } else "monotone integral", "\n")
  cat("  Covariates :", paste(x$x_inputs, collapse = ", "), "\n")
  cat("  K (knots)  :", x$K, "\n")
  cat("  Best epoch :", x$best_epoch, "\n")
  cat("  pF domain  : [", x$pf_left, ",", x$pf_right, "]\n")
  cat("  S3 residual:", if (identical(x$s3_form, "equality"))
        "theta(pF1) == 0 (equality)" else
        "theta(pF1) <= 0 (as published)", "\n")
  invisible(x)
}

#' Summary method for swrc_fit
#' @param object An `swrc_fit` object.
#' @param ... Ignored.
#' @return Invisibly returns `object` (called for its side effect of printing
#'   a detailed summary including covariates, training parameters, and loss
#'   weights to the console).
#' @export
summary.swrc_fit <- function(object, ...) {
  cat("=== soilFlux: swrc_fit object ===\n")
  cat("Output head :", if (isFALSE(object$monotone)) {
        if (identical(object$free_head, "integral"))
          "signed integral (ablation: no sign constraint)" else
          "free sigmoid (ablation; theta_s is NOT identified)"
      } else "monotone integral", "\n")
  cat("Covariates  :", paste(object$x_inputs, collapse = ", "), "\n")
  cat("Knots (K)   :", object$K, "\n")
  cat("Best epoch  :", object$best_epoch, "\n")
  cat("pF domain   : [", object$pf_left, ",", object$pf_right, "]\n")
  cat("Theta factor:", object$theta_factor, "\n")
  cat("\nLoss weights:\n")
  cat("  lambda_wet :", object$lambdas$lambda_wet, "\n")
  cat("  lambda_dry :", object$lambdas$lambda_dry, "\n")
  cat("  lambda3    :", object$lambdas$lambda3,    "\n")
  cat("  lambda4    :", object$lambdas$lambda4,    "\n")
  cat("  lambda5    :", object$lambdas$lambda5,    "\n")
  cat("  lambda6    :", object$lambdas$lambda6,    "\n")
  cat("  S3 form    :", if (identical(object$s3_form, "equality"))
        "equality, theta(pF1) == 0" else
        "inequality, theta(pF1) <= 0 (as published)", "\n")
  invisible(object)
}
