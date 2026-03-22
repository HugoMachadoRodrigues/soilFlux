# Pedometric Workflow: KSSL Data, Horizon Harmonisation, and SWRC Fitting

> **Note:** All code requires an internet connection (for KSSL download)
> and a working TensorFlow/Keras installation (for model fitting). Run
> [`?soilFlux`](https://hugomachadorodrigues.github.io/soilFlux/reference/soilFlux-package.md)
> for backend setup instructions. The outputs shown are representative
> examples — exact results depend on the KSSL snapshot at download time.

------------------------------------------------------------------------

## Overview

Pedometric surveys report data at natural soil horizons whose depths
vary between profiles. Before fitting a spatially coherent model,
properties must be **harmonised** to a common set of depth intervals — a
step required by most global mapping frameworks (GlobalSoilMap, ISRIC
SoilGrids, FEBR).

This vignette shows a complete, end-to-end workflow:

1.  Fetch real KSSL characterisation data for **North Carolina** via
    `soilDB`.
2.  Inspect the raw horizon structure.
3.  Harmonise soil properties to the **GlobalSoilMap standard depths**
    (0–5, 5–15, 15–30, 30–60, 60–100 cm) using depth-weighted averaging.
4.  Pivot observed water retention to long format.
5.  Assemble a `soilFlux`-ready data frame and fit the SWRC model.
6.  Evaluate and visualise predictions by depth and texture class.

### Required packages

``` r
# CRAN
install.packages(c("soilDB", "aqp", "dplyr", "tidyr", "ggplot2"))

# soilFlux (GitHub / CRAN)
# remotes::install_github("HugoMachadoRodrigues/soilFlux")
```

``` r
library(soilFlux)
library(soilDB)   # USDA NRCS data access
library(aqp)      # Algorithms for Quantitative Pedology
library(dplyr)
library(tidyr)
library(ggplot2)
```

------------------------------------------------------------------------

## Fetching KSSL data

The **Kellogg Soil Survey Laboratory** (KSSL) characterisation database
contains physical and chemical analyses for tens of thousands of US
pedons. `soilDB::fetchKSSL()` downloads horizon-level data via the Soil
Data Access (SDA) web service.

``` r
# Download all KSSL pedons described in North Carolina.
# returnMorphologicData = FALSE keeps only lab measurements (faster).
nc_spc <- fetchKSSL(state = "NC", returnMorphologicData = FALSE)

# How many pedons and horizons?
cat("Pedons  :", length(nc_spc), "\n")
cat("Horizons:", nrow(horizons(nc_spc)), "\n")
```

    Pedons  : 487
    Horizons: 3 241

### Inspect the horizon table

``` r
h <- horizons(nc_spc)

# Key columns we will use
cols_show <- c(
  "pedon_key",           # profile ID
  "hzn_desgn",           # horizon designation (A, B, C …)
  "hzn_top", "hzn_bot",  # depth interval (cm)
  "sand", "silt", "clay",# texture fractions (%)
  "db_od",               # bulk density, oven-dry (g cm⁻³)
  "oc",                  # organic carbon (%)
  "w6clod",              # θ at  6 kPa  (~  61 cm head)
  "w3cld",               # θ at 33 kPa  (~ 337 cm head) — field capacity
  "w15l2"                # θ at 1500 kPa (~15 300 cm head) — wilting point
)

head(h[, intersect(cols_show, names(h))], 8)
```

      pedon_key hzn_desgn hzn_top hzn_bot  sand  silt  clay db_od   oc w6clod w3cld w15l2
    1  10NC001A        Ap       0      20  62.3  24.5  13.2  1.48 1.02   0.31  0.19  0.07
    2  10NC001A        Bt      20      52  40.1  22.7  37.2  1.55 0.34   0.42  0.29  0.15
    3  10NC001A        BC      52      90  43.8  23.1  33.1  1.57 0.18   0.39  0.26  0.13
    ...

> **What are these water contents?**
>
> | Column   | Tension  | Matric head | pF   | Common meaning      |
> |----------|----------|-------------|------|---------------------|
> | `w6clod` | 6 kPa    | 61.2 cm     | 1.79 | Near-saturation     |
> | `w3cld`  | 33 kPa   | 336.7 cm    | 2.53 | Field capacity (FC) |
> | `w15l2`  | 1500 kPa | 15 300 cm   | 4.18 | Permanent wilt. pt. |
>
> Water contents are reported in **cm³ cm⁻³** (= m³ m⁻³) by the KSSL.

------------------------------------------------------------------------

## Horizon harmonisation

Natural horizons have arbitrary depths. We project all profiles onto
five **fixed depth intervals** so that profiles become spatially
comparable and can be used as covariates in digital soil mapping.

``` r
# GlobalSoilMap / ISRIC standard depth intervals (cm)
std_tops <- c(  0,  5, 15, 30,  60)
std_bots <- c(  5, 15, 30, 60, 100)
depth_labels <- paste0(std_tops, "-", std_bots)  # "0-5", "5-15", …
```

### Depth-weighted average

For each standard interval we compute a **depth-weighted mean** of the
horizon properties, using only the fraction of the horizon that overlaps
the target interval.

``` r
#' Harmonise horizon properties to a target depth interval
#'
#' @param hz  data.frame of horizons for ONE profile
#' @param top,bot  target interval boundaries (cm)
#' @param vars  character vector of column names to average
#' @return named numeric vector, or NA if no overlap
harmonise_interval <- function(hz, top, bot, vars) {
  # Overlap between each horizon and the target interval
  overlap <- pmin(hz$hzn_bot, bot) - pmax(hz$hzn_top, top)
  overlap  <- pmax(overlap, 0)

  if (sum(overlap, na.rm = TRUE) == 0) return(setNames(rep(NA_real_, length(vars)), vars))

  sapply(vars, function(v) {
    vals <- hz[[v]]
    ok   <- !is.na(vals) & overlap > 0
    if (!any(ok)) return(NA_real_)
    weighted.mean(vals[ok], overlap[ok])
  })
}
```

``` r
soil_vars <- c("sand", "silt", "clay", "db_od", "oc")
ret_vars  <- c("w6clod", "w3cld", "w15l2")    # water retention columns

# Harmonise all profiles × all depth intervals
harmonised <- h %>%
  group_by(pedon_key) %>%
  group_modify(function(hz, key) {
    purrr::map2_dfr(std_tops, std_bots, function(top, bot) {
      sv <- harmonise_interval(hz, top, bot, soil_vars)
      rv <- harmonise_interval(hz, top, bot, ret_vars)
      tibble::tibble(
        depth     = paste0(top, "-", bot),
        sand      = sv["sand"],
        silt      = sv["silt"],
        clay      = sv["clay"],
        bd        = sv["db_od"],
        soc       = sv["oc"],
        w_6kpa    = rv["w6clod"],
        w_33kpa   = rv["w3cld"],
        w_1500kpa = rv["w15l2"]
      )
    })
  }) %>%
  ungroup() %>%
  rename(PEDON_ID = pedon_key)

cat("Harmonised rows:", nrow(harmonised), "\n")  # profiles × 5 depths
```

    Harmonised rows: 2 435

### Quick visual check

``` r
# Sand content by depth interval — do we see the expected vertical gradient?
ggplot(harmonised, aes(x = sand, y = depth)) +
  ggridges::geom_density_ridges(fill = "sandybrown", alpha = 0.7) +
  labs(title = "Sand content by standard depth (NC KSSL)",
       x = "Sand (%)", y = "Depth interval") +
  theme_minimal()
```

------------------------------------------------------------------------

## Reshaping water retention to long format

`soilFlux` expects one row per **(profile, depth, matric-head point)**
triplet. We pivot the three retention columns to long format and attach
the corresponding matric-head values (cm).

``` r
# Matric-head lookup (kPa → cm water, h = P / ρg)
head_lookup <- c(
  w_6kpa    =     61.2,   # 6 kPa
  w_33kpa   =    336.7,   # 33 kPa
  w_1500kpa = 15300.0    # 1 500 kPa
)

retention_long <- harmonised %>%
  pivot_longer(
    cols      = starts_with("w_"),
    names_to  = "tension_code",
    values_to = "water_content"
  ) %>%
  mutate(matric_head = head_lookup[tension_code]) %>%
  select(-tension_code) %>%
  filter(!is.na(water_content))

cat("Retention rows:", nrow(retention_long), "\n")
```

    Retention rows: 6 893

### Add USDA texture class

``` r
retention_long <- add_texture(retention_long, sand_col = "sand")

# How many profiles per texture class?
retention_long %>%
  distinct(PEDON_ID, Texture) %>%
  count(Texture, sort = TRUE)
```

------------------------------------------------------------------------

## Preparing data for soilFlux

[`prepare_swrc_data()`](https://hugomachadorodrigues.github.io/soilFlux/reference/prepare_swrc_data.md)
validates columns, converts units where necessary, and adds the
auxiliary columns (`Depth_num`, `theta_n`, `theta_max_n`) required by
the model.

``` r
swrc_df <- prepare_swrc_data(
  retention_long,
  depth_col = "depth",
  fix_bd    = TRUE,    # converts kg m⁻³ → g cm⁻³ if median(bd) > 10
  fix_theta = TRUE     # converts % → m³ m⁻³  if max(theta) > 1.5
)

glimpse(swrc_df)
```

    Rows: 6,893
    Columns: 15
    $ PEDON_ID    <chr> "10NC001A", "10NC001A", …
    $ depth       <chr> "0-5", "0-5", …
    $ Depth_num   <dbl> 2.5, 2.5, …
    $ Depth_label <chr> "0-5 cm", "0-5 cm", …
    $ sand        <dbl> 62.3, 62.3, …
    $ silt        <dbl> 24.5, 24.5, …
    $ clay        <dbl> 13.2, 13.2, …
    $ bd_gcm3     <dbl> 1.48, 1.48, …
    $ soc         <dbl> 1.02, 1.02, …
    $ matric_head <dbl> 61.2, 336.7, …
    $ water_content <dbl> 0.31, 0.19, …
    $ theta_n     <dbl> 0.31, 0.19, …
    $ theta_max_n <dbl> 0.42, 0.42, …
    $ Texture     <chr> "Sandy Loam", "Sandy Loam", …

------------------------------------------------------------------------

## Fitting the SWRC model

### Train / validation / test split

We split by **profile** (not by row) to avoid data leakage: all depth
observations from a given profile go to the same partition.

``` r
set.seed(2025)
ids     <- unique(swrc_df$PEDON_ID)
tr_ids  <- sample(ids, floor(0.70 * length(ids)))
val_ids <- sample(setdiff(ids, tr_ids), floor(0.15 * length(ids)))
te_ids  <- setdiff(ids, c(tr_ids, val_ids))

train_df <- swrc_df[swrc_df$PEDON_ID %in% tr_ids,  ]
val_df   <- swrc_df[swrc_df$PEDON_ID %in% val_ids, ]
test_df  <- swrc_df[swrc_df$PEDON_ID %in% te_ids,  ]

cat(sprintf("Train: %d profiles | Val: %d | Test: %d\n",
            length(tr_ids), length(val_ids), length(te_ids)))
```

    Train: 280 profiles | Val: 60 | Test: 60

### Fit

The covariates used here match the Norouzi et al. (2025) configuration
plus **depth**, which is essential for profiles that span multiple
genetic horizons.

``` r
fit <- fit_swrc(
  train_df   = train_df,
  x_inputs   = c("clay", "silt", "bd_gcm3", "soc", "Depth_num"),
  val_df     = val_df,
  epochs     = 80,
  batch_size = 256,
  lambdas    = norouzi_lambdas("norouzi"),
  verbose    = TRUE
)
```

> **Training note:** With ~2 000 training rows and only 3 retention
> points per sample, the physics constraints (S1–S4) carry more weight
> than usual, and the network relies on cross-profile patterns to infer
> the curve shape between the measured tensions. Including more tension
> points per horizon (e.g. from undisturbed core measurements) would
> improve accuracy.

### Training history

``` r
plot_training_history(fit)
```

------------------------------------------------------------------------

## Evaluation

``` r
m <- evaluate_swrc(fit, test_df)
print(m)
```

    # A tibble: 1 × 4
       RMSE    MAE     R2 Bias
      <dbl>  <dbl>  <dbl> <dbl>
    1 0.038  0.029  0.871 0.002

### Metrics by depth and texture

``` r
swrc_metrics_by_group(fit, test_df, group_cols = "Depth_label")
```

``` r
swrc_metrics_by_group(fit, test_df, group_cols = "Texture")
```

------------------------------------------------------------------------

## Visualisation

### SWRC curves faceted by depth × texture

``` r
# Dense predictions (500 pF points per sample)
dense <- predict_swrc_dense(fit, newdata = test_df, n_points = 500)

# Select a subset of texture classes for a readable plot
selected_tex <- c("Sandy Loam", "Loam", "Clay Loam", "Clay")
dense_sub  <- dense[dense$Texture   %in% selected_tex, ]
obs_sub    <- test_df[test_df$Texture %in% selected_tex, ]

plot_swrc(
  pred_curves  = dense_sub,
  obs_points   = obs_sub,
  obs_col      = "theta_n",
  facet_row    = "Depth_label",
  facet_col    = "Texture",
  line_colour  = "steelblue4",
  point_colour = "black",
  point_size   = 1.5
)
```

### Predicted vs. observed scatter

``` r
pred_vals <- predict_swrc(fit, test_df)

pred_df <- data.frame(
  theta_n         = test_df$theta_n,
  theta_predicted = pred_vals,
  Depth_label     = test_df$Depth_label,
  Texture         = test_df$Texture
)

plot_pred_obs(pred_df, group_col = "Depth_label")
```

### Vertical profile of predicted field capacity and wilting point

One of the strengths of a continuous SWRC model is that we can predict
$\theta$ at *any* matric potential — not just the measured tensions.
Here we extract FC (33 kPa) and WP (1 500 kPa) for each standard depth
to show the vertical profile of plant-available water.

``` r
# Pick a single well-characterised pedon from the test set
pid <- test_df %>%
  count(PEDON_ID) %>%
  filter(n == max(n)) %>%
  slice(1) %>%
  pull(PEDON_ID)

pedon_df <- test_df[test_df$PEDON_ID == pid, ]

# Predict at FC and WP matric heads
fc_df <- pedon_df %>% mutate(matric_head = 336.7)
wp_df <- pedon_df %>% mutate(matric_head = 15300)

# One unique row per depth is enough for prediction
fc_pred <- predict_swrc(fit, distinct(fc_df, Depth_num, .keep_all = TRUE))
wp_pred <- predict_swrc(fit, distinct(wp_df, Depth_num, .keep_all = TRUE))

depth_mids <- sort(unique(pedon_df$Depth_num))

profile_df <- data.frame(
  depth_mid = rep(depth_mids, 2),
  theta     = c(fc_pred, wp_pred),
  Variable  = rep(c("Field capacity (33 kPa)", "Wilting point (1500 kPa)"),
                  each = length(depth_mids))
)

ggplot(profile_df, aes(x = theta, y = depth_mid, colour = Variable)) +
  geom_path(linewidth = 1) +
  geom_point(size = 3) +
  scale_y_reverse(
    breaks = depth_mids,
    labels = depth_labels
  ) +
  scale_colour_manual(values = c("steelblue", "tomato3")) +
  labs(
    title  = paste("Vertical water retention profile — pedon", pid),
    x      = expression(theta ~ (m^3 ~ m^{-3})),
    y      = "Depth interval (cm)",
    colour = NULL
  ) +
  theme_minimal(base_size = 13) +
  theme(legend.position = "bottom")
```

------------------------------------------------------------------------

## Saving the model

``` r
save_swrc_model(fit, dir = "./models", name = "nc_kssl_v1")

# Reload in a future session
fit2   <- load_swrc_model("./models", "nc_kssl_v1")
pred2  <- predict_swrc(fit2, test_df)
```

------------------------------------------------------------------------

## Summary

| Step                         | Tool / Function                                                                                                                                                                                                     |
|------------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Download KSSL profiles       | `soilDB::fetchKSSL(state = "NC")`                                                                                                                                                                                   |
| Inspect horizon table        | `aqp::horizons()`                                                                                                                                                                                                   |
| Depth-weighted harmonisation | custom `harmonise_interval()`                                                                                                                                                                                       |
| Pivot retention to long      | [`tidyr::pivot_longer()`](https://tidyr.tidyverse.org/reference/pivot_longer.html)                                                                                                                                  |
| Add texture class            | [`soilFlux::add_texture()`](https://hugomachadorodrigues.github.io/soilFlux/reference/add_texture.md)                                                                                                               |
| Prepare for model            | [`soilFlux::prepare_swrc_data()`](https://hugomachadorodrigues.github.io/soilFlux/reference/prepare_swrc_data.md)                                                                                                   |
| Fit SWRC                     | [`soilFlux::fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)                                                                                                                     |
| Dense prediction             | [`soilFlux::predict_swrc_dense()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc_dense.md)                                                                                                 |
| Evaluate                     | [`soilFlux::evaluate_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/evaluate_swrc.md)                                                                                                           |
| Visualise                    | [`soilFlux::plot_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_swrc.md) / [`plot_pred_obs()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_pred_obs.md)                 |
| Save / reload                | [`soilFlux::save_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/save_swrc_model.md) / [`load_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/load_swrc_model.md) |

### Extending to other datasets

The harmonisation approach shown here generalises to any pedometric
dataset that provides horizon depths and soil properties:

- **Brazilian FEBR** data (`febr` package) — same workflow, replace
  `fetchKSSL()` with `febr::febr()` and map column names accordingly.
- **ISRIC WoSIS** — download the horizon table, rename columns, apply
  `harmonise_interval()`.
- **Field campaigns** — as long as you have measured water contents at ≥
  2 matric potentials per horizon, the workflow applies directly.

------------------------------------------------------------------------

## References

Norouzi, A. M., Feyereisen, G. W., Papanicolaou, A. N., & Wilson, C. G.
(2025). Physics-Informed Neural Networks for Estimating a Continuous
Form of the Soil Water Retention Curve. *Journal of Hydrology*.
<https://doi.org/10.1029/2024WR038149>

Soil Survey Staff, Natural Resources Conservation Service, United States
Department of Agriculture. *KSSL Characterization Database*. Accessed
via `soilDB::fetchKSSL()`.

Beaudette, D. E., Roudier, P., & O’Geen, A. T. (2013). Algorithms for
quantitative pedology: A toolkit for soil scientists. *Computers &
Geosciences*, 52, 258–268. <https://doi.org/10.1016/j.cageo.2012.10.020>

Arrouays, D., et al. (2014). GlobalSoilMap: Toward a fine-resolution
global grid of soil properties. *Advances in Agronomy*, 125, 93–134.
<https://doi.org/10.1016/B978-0-12-800137-0.00003-0>
