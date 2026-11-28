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
if (FALSE) { # \dontrun{
if (reticulate::py_module_available("tensorflow")) {
  f  <- prepare_swrc_data(swrc_example, depth_col = "depth")
  fit <- fit_swrc(df,
                  x_inputs = c("clay", "silt", "bd_gcm3", "soc", "Depth_num"),
                  epochs = 2L, verbose = FALSE)
  head(predict_theta_s(fit, df))

  # Refused on a free-head model, where theta_s is not identified:
  free <- fit_swrc(df,
                   x_inputs = c("clay", "silt", "bd_gcm3", "soc", "Depth_num"),
                   epochs = 2L, monotone = FALSE, verbose = FALSE)
  try(predict_theta_s(free, df))
}
} # }
```
