# CRAN submission comments — soilFlux 0.2.0

## Summary

This release fixes two defects in the training loss that changed every
fitted model. Some default arguments change as a result. Every earlier
behaviour remains available through an argument, and `NEWS.md` lists each
change.

0.1.10 was published on 2026-11-30, two days ago. I know CRAN asks for one
to two months between updates. I am asking for an exception only because
0.1.10 trains wrong models under its default arguments. Both defects are
described below. If you would prefer that I wait, please say so.

## What changed since 0.1.10

* **The data term of the loss was ten times the MSE.** The wet/dry split
  argument (`wet_split_cm = 4.2`) was meant as pF 4.2 but was read as 4.2 cm.
  Every observation therefore fell on the "dry" side, and the data term was
  weighted ×10 against the physics penalties. The new default
  (`wet_split_cm = NULL`) uses a single, equally weighted data term.
* **One physics residual (S1) was always zero.** It took the analytic second
  derivative of a piecewise-linear curve, which is zero inside every segment,
  so the curve's actual kinks were never penalised. S1 is now a discrete
  second difference at the knots.
* **Collocation points are now redrawn every epoch, from real rows of the
  training data.** They used to be drawn once, from covariates sampled
  independently, so the sand, silt and clay fractions did not sum to 100.
  The old behaviour is available through two arguments,
  `resample_colloc = FALSE` and `colloc_covariates = "uniform"`.
* **New option `free_head = "integral"`.** It is an unconstrained variant of
  the monotone output head, added as a control.
* **The training step is now compiled with `tensorflow::tf_function()`.**
  This is several times faster. `compile = FALSE` restores eager execution.
  `make_train_step()` now takes the collocation tensors at each call instead
  of when it is created; `fit_swrc()` is its only caller in the package.

## Test environments

* macOS 27.2.1 (aarch64-apple-darwin23), R 4.6.2: local
  `R CMD check --as-cran --run-donttest`.
* GitHub Actions (R-CMD-check, on commit f114a7a): ubuntu-latest (R release,
  devel, oldrel-1), windows-latest (release), macos-latest (release). All passed.

## R CMD check results

0 errors | 0 warnings | 3 notes

The third note, "Skipping checking HTML validation", comes from the old
HTML Tidy installed on this machine and is not about the package.

> checking CRAN incoming feasibility ... NOTE
> Days since last update: 2

The reason is in the Summary above.

> checking examples ... NOTE
> Examples with CPU (user + system) or elapsed time > 5s

The examples over the threshold all build or fit a small TensorFlow model.
Each one is inside `\donttest{}` and guarded by
`reticulate::py_module_available("tensorflow")`, so it is skipped where
TensorFlow is absent. This note was also present for 0.1.9 and 0.1.10.

## Notes for the reviewer

### Python / TensorFlow dependency

Unchanged since 0.1.9. At run time the package needs Python (>= 3.8) and
TensorFlow (>= 2.14), through `reticulate`, as the CRAN packages
`tensorflow` and `keras3` do.

* The package installs without Python or TensorFlow present.
* Every example that calls TensorFlow is in `\donttest{}` and guarded as
  described above.
* Tests that need TensorFlow are skipped with `testthat::skip_if_not()` when
  it is absent.

### Reverse dependencies

None.
