# Extract saturated water content (theta_s) from covariates

Uses the `param_model` (which maps covariate inputs to theta_s) to
extract the modelled saturated water content for each row of `newdata`.

## Usage

``` r
predict_theta_s(object, newdata)
```

## Arguments

- object:

  A `swrc_fit` object.

- newdata:

  Data frame with covariate columns.

## Value

Numeric vector of theta_s values (m3/m3).

## Examples

``` r
# \donttest{
if (reticulate::py_module_available("tensorflow")) {
  # A deliberately small, fast fit: 20 pedons, K = 16 and 50 collocation
  # points per residual set. The point here is the interface, not the
  # model -- see the vignette for a realistic configuration.
  d  <- prepare_swrc_data(swrc_example, depth_col = "depth")
  d  <- d[d$PEDON_ID %in% utils::head(unique(d$PEDON_ID), 20L), ]
  x  <- c("clay", "silt", "bd_gcm3", "soc", "Depth_num")
  SM <- list(K = 16L, S1 = 50L, S2 = 50L, S3 = 50L, S4 = 50L,
             epochs = 2L, verbose = FALSE)
  fit <- do.call(fit_swrc, c(list(train_df = d, x_inputs = x), SM))
  head(predict_theta_s(fit, d))

  # Refused on a free-head model, where theta_s is not identified:
  free <- do.call(fit_swrc,
                  c(list(train_df = d, x_inputs = x, monotone = FALSE), SM))
  try(predict_theta_s(free, d))
}
# }
```
