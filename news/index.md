# Changelog

## soilFlux 0.1.7

A correctness release. No fitting behaviour changes: every result
produced with 0.1.6 reproduces under 0.1.7, because the only functional
changes reject input that 0.1.6 accepted and then mishandled.

### Breaking change (restores the pre-0.1.6 signature)

- **[`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  argument order.** 0.1.6 inserted `monotone` as the third parameter,
  ahead of `val_df`. A positional call `fit_swrc(train, x, valid)` that
  was correct in every earlier version therefore passed the validation
  frame into the architecture switch. In most cases that failed with an
  opaque “the condition has length \> 1” from deep inside
  [`build_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_swrc_model.md);
  for a single-row, single-column `val_df` it silently selected the
  **free** output head and trained a non-monotone model while reporting
  a monotone one. `monotone` now sits after `K`, so positions 1-11 are
  identical to 0.1.5 and earlier. Calls that named their arguments –
  including every script used for the accompanying article – are
  unaffected.

### Bug fixes

- **`monotone` is now validated** in
  [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  and
  [`build_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_swrc_model.md):
  it must be a non-missing logical scalar. This matters beyond a clearer
  error, because
  [`predict_theta_s()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_theta_s.md),
  [`print()`](https://rdrr.io/r/base/print.html) and
  [`summary()`](https://rdrr.io/r/base/summary.html) read it back with
  [`isFALSE()`](https://rdrr.io/r/base/Logic.html), which is `FALSE` for
  any non-logical value. An unvalidated `monotone` made those three
  guards silently wrong: a free-head model could be reported as monotone
  and
  [`predict_theta_s()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_theta_s.md)
  would return values from a `theta_s` layer that never received a
  gradient.

- [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  also validates `train_df`, `x_inputs` and `val_df`, and now does all
  of its argument checking *before* initialising Python, so a bad call
  is rejected with a useful message where TensorFlow is absent.

- **[`make_obs_matrices()`](https://hugomachadorodrigues.github.io/soilFlux/reference/make_obs_matrices.md),
  [`make_profile_array()`](https://hugomachadorodrigues.github.io/soilFlux/reference/make_profile_array.md)
  and
  [`residual_to_tensors()`](https://hugomachadorodrigues.github.io/soilFlux/reference/residual_to_tensors.md)**
  now require `length(knot_grid) == K`. The default `knot_grid` tracks
  `K`, so the two only disagree when both are supplied; that mismatch
  previously recycled the knot column into a `K`-row slice without
  complaint.

### Documentation

- [`predict_swrc_dense()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc_dense.md)’s
  `pf_range` was documented as defaulting to `c(-2, 7.6)`. It defaults
  to `NULL`, which inherits the range the model was fitted over – the
  same thing only when the fit used the default boundaries.

- [`load_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/load_swrc_model.md)’s
  return value was documented as excluding `param_model`, which it does
  reconstruct.

- [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)’s
  `w_wet` and `w_dry` now state that they are a *second* wet/dry
  weighting, multiplying with `lambda_wet` and `lambda_dry` over the
  same `wet_split_cm` split: `w_dry = 10` on top of `lambda_dry = 10`
  weights the dry end a hundredfold.

- Every exported function now has an example (eight had none). The
  [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  example additionally exercises `s3_form = "equality"` and
  `monotone = FALSE`, the two options 0.1.6 introduced, and
  [`compute_physics_loss()`](https://hugomachadorodrigues.github.io/soilFlux/reference/compute_physics_loss.md)
  gained an example contrasting the two S3 forms.

### Testing

- New `test-arg-contracts.R` locks the public signature of
  [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  – including `val_df` in third position – and covers every validation
  added here. It needs no TensorFlow.

## soilFlux 0.1.6

### New features

- **`fit_swrc(s3_form = )`** and **`compute_physics_loss(s3_form = )`**:
  the S3 dry-end residual can now be imposed as an equality, penalising
  `mean |theta(pF1)|` instead of `mean relu(theta(pF1))`. The default
  remains `"inequality"`, exactly as published by Norouzi et al. (2025),
  so replication is unaffected.

  The published inequality asks only for `theta(pF 7.6) <= 0`, which any
  non-positive value satisfies at zero cost. Under a monotone decreasing
  curve the penalty therefore pushes the whole dry end below zero, which
  drags `theta(pF 6.2)` negative and puts S3 in direct conflict with S2
  (`theta(pF 6.2) >= 0`). Measured over 462 test horizons, S3 is
  satisfied in 100% of curves at every lambda while S2 never exceeds
  90.7%: S2 is the constraint that gives way. Since the physical
  statement is that water content at oven dryness *is* zero rather than
  at most zero, the equality form expresses the intended constraint and
  removes the conflict.

  Neither form excludes the degenerate solution `theta == 0`, which
  satisfies all four residuals exactly; only the data term does.

### Bug fixes

- **`physics.R`**: `S1`–`S4` of zero now genuinely switch a residual
  term off.
  [`build_residual_sets()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_residual_sets.md)
  previously failed with *replacement has 1 row, data has 0* when a
  count was zero, and
  [`compute_physics_loss()`](https://hugomachadorodrigues.github.io/soilFlux/reference/compute_physics_loss.md)
  returned `NaN` from `tf$reduce_mean()` over an empty tensor, silently
  poisoning the total loss. Both are fixed and covered by tests, which
  makes physics-free ablations possible for the first time.
- **`io.R`**:
  [`load_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/load_swrc_model.md)
  rebuilt the network with default `hidden` and `dropout` regardless of
  what the saved model used, because
  [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  never recorded them. Any model trained with a non-default architecture
  therefore came back with a different topology. `monotone`, `hidden`,
  `dropout` and `s3_form` are now stored in the metadata and restored,
  with fallbacks so that models saved by earlier versions still load.
- **`predict.R`**:
  [`predict_theta_s()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_theta_s.md)
  now aborts on a fit made with `monotone = FALSE` instead of returning
  numbers. The free output head bypasses the `theta_s` branch, so that
  branch receives no gradient and keeps its random initialisation; the
  returned values were meaningless.
- **`train.R`**: [`print()`](https://rdrr.io/r/base/print.html) and
  [`summary()`](https://rdrr.io/r/base/summary.html) of an `swrc_fit`
  now report which output head and which S3 form were used.

## soilFlux 0.1.5

CRAN release: 2026-03-26

### Bug fixes (CRAN reviewer requests)

- **DESCRIPTION**: removed single quotes around acronyms (`CNN1D-PINN`,
  `SWRC`, `pF`) — CRAN policy requires single quotes only for
  package/software names.
- **DESCRIPTION**: added `<doi:10.1029/2024WR038149>` link to the
  Norouzi et al.
  2025. reference; corrected journal name from *Journal of Hydrology* to
        *Water Resources Research*.
- **Documentation**: added missing `\value` tags to `predict.Rd`,
  `predict.swrc_fit.Rd`, `print.swrc_fit.Rd`, and `summary.swrc_fit.Rd`.
- **Examples**: replaced all `\dontrun{}` with `\donttest{}` throughout
  the package, as the examples can in principle be executed (they
  require TensorFlow, but are not inherently unrunnable).
- **io.R**: removed the default `dir = "./models/swrc"` path from
  [`save_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/save_swrc_model.md)
  to comply with CRAN policy against writing to the user’s home
  filespace by default; updated examples to use
  [`tempdir()`](https://rdrr.io/r/base/tempfile.html).

## soilFlux 0.1.4

### Bug fixes

- Updated `cran-comments.md` to reflect version 0.1.4 submission.
- Minor whitespace normalization in project configuration files.

## soilFlux 0.1.3

### Bug fixes

- Added prebuilt vignette index (`inst/doc/index.html`) to fix CRAN NOTE
  “VignetteBuilder field but no prebuilt vignette index”.
- Quoted technical acronyms (`'CNN1D-PINN'`, `'SWRC'`, `'pF'`) in
  DESCRIPTION to reduce spell-check NOTEs on CRAN incoming checks.

## soilFlux 0.1.2

### Bug fixes

- Fixed LaTeX PDF build error caused by Unicode character `≈` (U+2248)
  in `.Rd` documentation. Replaced with `\eqn{\approx}` in
  `make_obs_matrices` and `swrc_example` man pages.
- Added `inst/WORDLIST` with domain-specific terms (`SWRC`, `PINN`,
  `pF`, `Norouzi`, `matric`, `convolutional`, `positivity`) to suppress
  spell-check NOTEs on CRAN incoming checks.

## soilFlux 0.1.1

### Bug fixes

- Pre-built vignette output added to `inst/doc/` to avoid LaTeX/Pandoc
  WARNINGs during CRAN checks.
- Updated `.Rbuildignore` accordingly.

## soilFlux 0.1.0

- Initial CRAN submission.

### New features

- [`build_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_swrc_model.md)
  — CNN1D monotone-integral architecture (Norouzi et al. 2025).
- [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
  — Full training loop with physics constraints, early stopping, and
  configurable loss weights.
- [`predict_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc.md)
  — Point predictions at arbitrary pF / matric-head values.
- [`predict_swrc_dense()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc_dense.md)
  — Dense continuous SWRC curves for any number of soil profiles.
- [`predict_theta_s()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_theta_s.md)
  — Extract modelled saturated water content (θs).
- [`evaluate_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/evaluate_swrc.md)
  — Compute R², RMSE, MAE on a test set.
- [`swrc_metrics()`](https://hugomachadorodrigues.github.io/soilFlux/reference/swrc_metrics.md)
  /
  [`swrc_metrics_by_group()`](https://hugomachadorodrigues.github.io/soilFlux/reference/swrc_metrics_by_group.md)
  — Regression performance metrics.
- [`norouzi_lambdas()`](https://hugomachadorodrigues.github.io/soilFlux/reference/norouzi_lambdas.md)
  — Loss-weight configurations from Norouzi et al. (2025) Table 1.
- [`build_residual_sets()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_residual_sets.md)
  /
  [`residual_to_tensors()`](https://hugomachadorodrigues.github.io/soilFlux/reference/residual_to_tensors.md)
  — Physics collocation points (S1–S4).
- [`compute_physics_loss()`](https://hugomachadorodrigues.github.io/soilFlux/reference/compute_physics_loss.md)
  — Evaluate the four physics constraints.
- [`fit_minmax()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_minmax.md)
  /
  [`apply_minmax()`](https://hugomachadorodrigues.github.io/soilFlux/reference/apply_minmax.md)
  /
  [`invert_minmax()`](https://hugomachadorodrigues.github.io/soilFlux/reference/invert_minmax.md)
  — Column-wise min-max scaling.
- [`prepare_swrc_data()`](https://hugomachadorodrigues.github.io/soilFlux/reference/prepare_swrc_data.md)
  — Standardise raw soil data (units, depth parsing, theta
  normalisation).
- [`make_obs_matrices()`](https://hugomachadorodrigues.github.io/soilFlux/reference/make_obs_matrices.md)
  /
  [`make_profile_array()`](https://hugomachadorodrigues.github.io/soilFlux/reference/make_profile_array.md)
  — Build 3-D sequence arrays for the CNN1D.
- [`parse_depth()`](https://hugomachadorodrigues.github.io/soilFlux/reference/parse_depth.md)
  /
  [`parse_depth_column()`](https://hugomachadorodrigues.github.io/soilFlux/reference/parse_depth_column.md)
  — Parse depth strings to midpoint and label.
- [`pf_from_head()`](https://hugomachadorodrigues.github.io/soilFlux/reference/pf_from_head.md)
  /
  [`head_from_pf()`](https://hugomachadorodrigues.github.io/soilFlux/reference/head_from_pf.md)
  /
  [`pf_normalize()`](https://hugomachadorodrigues.github.io/soilFlux/reference/pf_normalize.md)
  /
  [`head_normalize()`](https://hugomachadorodrigues.github.io/soilFlux/reference/head_normalize.md)
  — pF / matric-head conversion helpers.
- [`fix_bd_units()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fix_bd_units.md)
  /
  [`theta_unit_factor()`](https://hugomachadorodrigues.github.io/soilFlux/reference/theta_unit_factor.md)
  — Automatic unit correction.
- [`save_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/save_swrc_model.md)
  /
  [`load_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/load_swrc_model.md)
  /
  [`swrc_model_exists()`](https://hugomachadorodrigues.github.io/soilFlux/reference/swrc_model_exists.md)
  — Model persistence (weights + metadata).
- [`plot_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_swrc.md)
  — Publication-quality SWRC curve figure.
- [`plot_pred_obs()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_pred_obs.md)
  — Predicted vs. observed scatter plot with metrics.
- [`plot_swrc_metrics()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_swrc_metrics.md)
  — Bar chart comparing model performance.
- [`plot_training_history()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_training_history.md)
  — Training / validation loss curves.
- [`classify_texture()`](https://hugomachadorodrigues.github.io/soilFlux/reference/classify_texture.md)
  /
  [`add_texture()`](https://hugomachadorodrigues.github.io/soilFlux/reference/add_texture.md)
  /
  [`texture_triangle()`](https://hugomachadorodrigues.github.io/soilFlux/reference/texture_triangle.md)
  — USDA texture classification and ternary diagram.
- `swrc_example` — Example soil characterization dataset.
