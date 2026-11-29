# CRAN submission comments — soilFlux 0.1.9

## Summary

This is an update to soilFlux 0.1.5, currently on CRAN (published
2026-03-26). It fixes a bug that could return a silently unusable model,
restores the `\donttest{}` example style requested during the 0.1.5 review,
and corrects documentation that overstated the package's accuracy.

## What changed since the version on CRAN

### A silent failure in the main entry point

`fit_swrc()` could return a model whose every weight was `NaN` without
reporting anything. The data loss is a sum over each batch, so one
non-finite target made the loss `NaN`, every gradient `NaN` and every
weight `NaN` after a single step; the model then predicted `NaN` for every
input. Early stopping could not intervene, because the running best starts
at `Inf` and `NaN < Inf` is not `TRUE`, so no weights were ever stored and
the restore step was a no-op.

The dataset shipped with the package, `swrc_example`, contains missing
water contents by design, so the package's own first example reproduced
this. `make_obs_matrices()` now drops rows with a missing covariate,
`matric_head` or `theta_n` and says how many, and `fit_swrc()` aborts when
an epoch loss is not finite.

### Examples

0.1.5 was accepted with `\donttest{}` throughout, as the reviewer asked. A
later commit reverted that, and by 0.1.8 the package carried 15
`\dontrun{}` blocks. This release restores `\donttest{}` and goes further:

* All ten blocks that require TensorFlow are `\donttest{}` **and** guarded
  by `if (reticulate::py_module_available("tensorflow"))`. On a machine
  without TensorFlow they do nothing, so `--run-donttest` cannot fail on
  them.
* Five examples that never needed TensorFlow -- `prepare_swrc_data()`,
  `build_residual_sets()`, `plot_swrc()`, `plot_pred_obs()` and
  `plot_swrc_metrics()` -- were wrapped in `\dontrun{}` for no reason and
  are now plain runnable examples. Measured individually, they take between
  0.01 s and 0.18 s.

### Vignettes

Earlier versions committed pre-built HTML in `inst/doc`. That made the
shipped vignettes drift months behind their sources, because `R CMD build`
ships `inst/doc` as-is instead of re-knitting. `inst/doc` has been removed
and the vignettes are built at package-build time, as on CRAN. All chunks
that would need TensorFlow or network access remain `eval = FALSE`, so the
vignettes build without either.

## Test environments

* macOS 15 (aarch64), R 4.5.x — local `R CMD check --as-cran`
* GitHub Actions: ubuntu-latest (R release, devel, oldrel-1),
  windows-latest (release), macos-latest (release)

## R CMD check results

0 errors | 0 warnings | 1 note

> checking HTML version of manual ... NOTE
> Skipping checking HTML validation: 'tidy' doesn't look like recent
> enough HTML Tidy.

This NOTE reports the age of the HTML Tidy binary on the local machine, not
a property of the package. It does not appear on the GitHub Actions
runners.

## Notes for the reviewer

### Python / TensorFlow dependency

The package needs Python (>= 3.8) and TensorFlow (>= 2.14) at runtime,
through `reticulate`, in the same way as the CRAN packages `tensorflow` and
`keras3`.

* Installation succeeds without Python or TensorFlow present.
* Every example that would call TensorFlow is inside `\donttest{}` and
  additionally guarded by `reticulate::py_module_available("tensorflow")`,
  so it is skipped rather than failed where TensorFlow is absent.
* Tests that need TensorFlow call `testthat::skip_if_not()`. The remainder
  --- including all of the new argument-contract and missing-data tests ---
  run without it.
* Functions that require TensorFlow raise a clear error when no usable
  Python environment is available.

### Reverse dependencies

None.
