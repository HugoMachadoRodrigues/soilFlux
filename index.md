# soilFlux

> **Physics-informed CNN1D for estimating the complete soil water
> retention curve (SWRC) as a continuous, monotone function of matric
> potential.**

![Van Genuchten vs CNN1D-PINN curves for Sandy, Loam and Clay
soils](reference/figures/swrc_curves.png)

------------------------------------------------------------------------

## Overview

Classical pedotransfer functions (PTFs) predict volumetric water content
(θ) at a handful of fixed pressure heads — field capacity (pF 2.0),
wilting point (pF 4.2), etc. — leaving gaps between measurements and
offering no guarantee of physical consistency.

**soilFlux** fills the entire curve. Given a soil sample described by
texture fractions, organic carbon, bulk density, and depth, the model
returns θ at *any* pF value in \[−2, 7.6\], with four physics
constraints baked into the loss function and strict monotonicity
guaranteed *by architecture*.

------------------------------------------------------------------------

## Why not Van Genuchten?

The Van Genuchten (1980) equation is the standard parametric SWRC model:

``` math
\theta(h) = \theta_r + \frac{\theta_s - \theta_r}{\left[1 + (\alpha\,h)^n\right]^{1-1/n}}
```

where *h* = matric potential (cm), θ_r = residual water content, θ_s =
saturated water content, α = inverse air-entry pressure, and *n* =
pore-size distribution index.

Fitting VG requires **measured data at several pressure heads per
sample** and a nonlinear optimiser — and the parametric form can still
violate monotonicity near the wet end. soilFlux replaces parameter
fitting with a single forward pass through a trained neural network:

``` math
\hat{\theta}(\text{pF}) = \theta_s - \int_0^{\text{pF}} \text{softplus}\!\bigl(s(t)\bigr)\,dt
```

where $`s(t)`$ is a Conv1D output and softplus \> 0 everywhere, so the
integral is strictly increasing and $`\hat{\theta}`$ is **strictly
decreasing** — *monotonicity is a structural property, not a
post-processing step.*

|  | Van Genuchten | Norouzi et al. (MLP-PINN) | soilFlux (CNN1D-PINN) |
|----|----|----|----|
| **Inputs** | Measured θ at ≥ 4 pressure heads | Texture, OC, BD, depth | Texture, OC, BD, depth |
| **Outputs** | θ at *any* h (after fitting) | θ at *any* pF (direct inference) | θ at *any* pF (direct inference) |
| **Backbone** | — | MLP | **Conv1D** |
| **Monotonicity** | Not guaranteed | ✅ By architecture | ✅ By architecture |
| **Physics constraints** | None | ✅ 4 residual constraints | ✅ 4 residual constraints (adapted) |
| **New samples** | Re-fit required | Single forward pass | Single forward pass |
| **Uncertainty** | Delta method / bootstrap | — | Prediction interval via ensemble |

------------------------------------------------------------------------

## Architecture

Norouzi et al. (2025) proposed their physics-informed approach using a
**multi-layer perceptron (MLP)** as the backbone. **soilFlux replaces
the MLP with a one-dimensional convolutional network (Conv1D)**,
treating the pF axis as an ordered sequence and letting the
convolutional filters learn local curvature patterns along the retention
curve.

[TABLE]

------------------------------------------------------------------------

## Loss function (adapted from Norouzi et al. 2025)

The loss function design — the wet/dry data split and all four physics
residual constraints (S1–S4) — is adapted directly from Norouzi et
al. (2025). The CNN1D backbone described above replaces their original
MLP.

The total training loss combines a **data term** and four **physics
residual terms**, each weighted by a tunable λ:

``` math
\mathcal{L} = \underbrace{\lambda_1 \mathcal{L}_{\text{wet}} + \lambda_2 \mathcal{L}_{\text{dry}}}_{\text{data loss}} + \underbrace{\lambda_3 \mathcal{L}_{S1} + \lambda_4 \mathcal{L}_{S2} + \lambda_5 \mathcal{L}_{S3} + \lambda_6 \mathcal{L}_{S4}}_{\text{physics loss}}
```

### Data loss

The observed data are split at matric head = 4.2 cm (pF ≈ 0.62, near
saturation) and weighted separately to balance the large dynamic range
of the curve:

``` math
\mathcal{L}_{\text{wet}} = \frac{1}{N_w}\sum_{i \in \text{wet}} \bigl(\hat\theta_i - \theta_i\bigr)^2, \qquad \mathcal{L}_{\text{dry}} = \frac{1}{N_d}\sum_{i \in \text{dry}} \bigl(\hat\theta_i - \theta_i\bigr)^2
```

with λ₁ = 1, λ₂ = 10 — the dry end is up-weighted because observed
values are close to zero and small absolute errors carry proportionally
more weight.

### Physics residuals

Collocation points {$`t_j`$} are sampled from each constraint domain at
each training step. Gradients are computed via automatic differentiation
(TensorFlow `GradientTape`).

**S1 — Linear dry end**   (domain: pF ∈ \[5.0, 7.6\], λ₃ = 1)

``` math
\mathcal{L}_{S1} = \frac{1}{M}\sum_{j} \left|\frac{\partial^2\hat\theta}{\partial \mathrm{pF}^2}\bigg|_{t_j}\right|
```

**S2 — Non-negativity**   (domain: pF = 6.2, λ₄ = 1 000)

``` math
\mathcal{L}_{S2} = \frac{1}{M}\sum_{j} \max\!\bigl(0,\,-\hat\theta(6.2)\bigr)
```

**S3 — Non-positivity**   (domain: pF = 7.6, λ₅ = 1 000)

``` math
\mathcal{L}_{S3} = \frac{1}{M}\sum_{j} \max\!\bigl(0,\,\hat\theta(7.6)\bigr)
```

**S4 — Saturated plateau**   (domain: pF ∈ \[−2.0, −0.3\], λ₆ = 1)

``` math
\mathcal{L}_{S4} = \frac{1}{M}\sum_{j} \left|\frac{\partial\hat\theta}{\partial \mathrm{pF}}\bigg|_{t_j}\right|
```

**S1** enforces that the curve becomes a straight line at the dry end
(orange region) — the most visible structural difference from Van
Genuchten, which continues to curve smoothly all the way to the dry end
(compare solid vs. dashed lines in the figure above). **S2/S3** act as
hard barriers that prevent the network from predicting negative or
positive water content at the physical bounds. **S4** penalises any
slope in the saturated plateau (blue region).

The default weights are accessed via `norouzi_lambdas("norouzi")`; a
smoother dry end uses `norouzi_lambdas("smooth")` (λ₃ = 10).

------------------------------------------------------------------------

## Performance

![Predicted versus observed water content on 2616 measurements from 113
held-out NCSS pedons, coloured by pF; R2 0.765, RMSE 0.054, MAE
0.039](reference/figures/pred_obs.png)

Measured on 2616 retention points from 462 curves over 113 **held-out
pedons** of the USDA NCSS Lab Data Mart, with the published
configuration (monotone head, Norouzi et al. 2025 weights). Pedons, not
horizons, were held out, so no part of a test profile was seen in
training:

| Metric            | soilFlux  | Rosetta 3 (texture + BD) | Rosetta 2 (texture) |
|-------------------|-----------|--------------------------|---------------------|
| R² (pooled)       | **0.765** | 0.605                    | 0.626               |
| R² (within-pedon) | **0.521** | 0.197                    | 0.238               |
| RMSE (m³ m⁻³)     | **0.054** | 0.070                    | 0.068               |
| MAE (m³ m⁻³)      | **0.039** | 0.055                    | 0.053               |
| Bias (m³ m⁻³)     | 0.009     | —                        | —                   |

The within-pedon R² is the demanding number: it measures the shape of
each individual curve rather than the spread between soils, and it is
where a continuous PTF has to earn its keep. Results vary with dataset
size, texture distribution and training length. The full comparison,
including ablations that isolate what the monotone architecture and the
physics residuals each contribute, is in the accompanying article.

See the [package
vignette](https://hugomachadorodrigues.github.io/soilFlux/articles/introduction.html)
for a reproducible workflow.

------------------------------------------------------------------------

## Tutorials & vignettes

| Vignette | Description |
|----|----|
| [**Introduction**](https://hugomachadorodrigues.github.io/soilFlux/articles/introduction.html) | Package overview, quick start, and core API walkthrough |
| [**Pedometric workflow with KSSL data**](https://hugomachadorodrigues.github.io/soilFlux/articles/pedometric-workflow.html) | End-to-end workflow following the USDA KSSL data model. The `fetchKSSL()` download step is shown but not executed — all code that runs uses the synthetic `swrc_example` |

### Pedometric workflow — what’s covered

The pedometric workflow tutorial walks through a complete data-science
pipeline following the USDA KSSL data model. The download step is shown
but **not executed**; every chunk that runs does so on the package’s
synthetic `swrc_example` dataset:

1.  **Data harmonisation** — depth standardisation with Bishop et
    al. (1999) mass-preserving quadratic splines (`mpspline2`) to five
    standard intervals (0–5, 5–15, 15–30, 30–60, 60–100 cm).
2.  **Texture analysis** — USDA texture classification, visualisation on
    a fully drawn texture triangle (filled class regions, boundary
    lines, class labels) using a pure ggplot2 ternary projection.
3.  **Model training** —
    [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md)
    on a 70 / 15 / 15 train/val/test split; training history plotted on
    a log₁₊ scale to show both the physics and data loss components
    clearly.
4.  **Dense prediction & extrapolation** —
    [`predict_swrc_dense()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc_dense.md)
    generates 500-point continuous SWRC curves extrapolated from pF −2
    to 7.6, well beyond the measured pressure range.
5.  **Evaluation** — scatter plot of predicted vs. observed θ with depth
    colour coding; per-texture-class performance metrics.
6.  **Vertical profile** — field capacity (pF 2.0) and wilting point (pF
    4.2) plotted against depth for a visual agronomic interpretation.

``` r

vignette("pedometric-workflow", package = "soilFlux")
```

------------------------------------------------------------------------

## Data and redistribution

**`soilFlux` does not bundle or redistribute any USDA-NRCS KSSL/NCSS,
OSSL, or other third-party soil dataset.**

The only dataset shipped with the package is `swrc_example`, and it is
**synthetic**: it is generated by `data-raw/create_example_data.R` from
van Genuchten (1980) curves under `set.seed(2025)` and contains no
measured record (see
[`?swrc_example`](https://hugomachadorodrigues.github.io/soilFlux/reference/swrc_example.md)).
Any soil profile identifier appearing in the vignettes (`EXAMPLE-001`,
`EXAMPLE-002`) is fictitious, as is every console output shown in a
fenced block.

Real soil characterisation data must be obtained by the user at runtime
through the official upstream tooling — for KSSL/NCSS that is
[`soilDB::fetchKSSL()`](http://ncss-tech.github.io/soilDB/reference/fetchKSSL.md).
`soilDB`, `aqp` and `mpspline2` are declared under `Suggests`, and every
chunk that touches the network is `eval = FALSE`, so nothing is
downloaded at build, check, or install time.

------------------------------------------------------------------------

## Installation

``` r

# Install from CRAN
install.packages("soilFlux")

# ...or the development version from GitHub
remotes::install_github("HugoMachadoRodrigues/soilFlux")

# Install TensorFlow/Keras backend (once per machine)
tensorflow::install_tensorflow()
```

**System requirements:** R ≥ 4.1, Python ≥ 3.8, TensorFlow ≥ 2.14,
keras3.

------------------------------------------------------------------------

## Quick start

This runs on `swrc_example`, the **synthetic** dataset bundled with the
package (see *Example data* below). It is generated from the van
Genuchten equation, so a fit on it is far easier than a fit on measured
soil, and the accuracy below says nothing about performance on real
pedons. It also carries missing water contents by design, which is why
rows are dropped. Exact values will differ between machines, because
TensorFlow fits are not bit-reproducible across platforms.

``` r

library(soilFlux)

# 1. Prepare data ──────────────────────────────────────────────────────────
data("swrc_example")
df <- prepare_swrc_data(swrc_example, depth_col = "depth")

ids     <- unique(df$PEDON_ID)
set.seed(42)
tr_ids  <- sample(ids, floor(0.70 * length(ids)))
val_ids <- sample(setdiff(ids, tr_ids), floor(0.15 * length(ids)))
te_ids  <- setdiff(ids, c(tr_ids, val_ids))

train_df <- df[df$PEDON_ID %in% tr_ids,  ]
val_df   <- df[df$PEDON_ID %in% val_ids, ]
test_df  <- df[df$PEDON_ID %in% te_ids,  ]

# 2. Fit model ─────────────────────────────────────────────────────────────
fit <- fit_swrc(
  train_df = train_df,
  x_inputs = c("clay", "silt", "bd_gcm3", "soc", "Depth_num"),
  val_df   = val_df,
  epochs   = 80,
  lambdas  = norouzi_lambdas("norouzi"),
  verbose  = TRUE
)

# 3. Evaluate on test set ──────────────────────────────────────────────────
evaluate_swrc(fit, test_df)
#> make_obs_matrices(): dropped 9 of 720 rows with a missing covariate,
#>   head or theta_n.
#> # A tibble: 1 × 4
#>      R2   RMSE    MAE     n
#>   <dbl>  <dbl>  <dbl> <int>
#> 1 0.833 0.0915 0.0744   709

# 4. Predict the full continuous curve ─────────────────────────────────────
dense <- predict_swrc_dense(fit, newdata = test_df, n_points = 500)

# 5. Plot ──────────────────────────────────────────────────────────────────
plot_swrc(dense, obs_points = test_df,
          obs_col   = "theta_n",
          facet_row = "Depth_label",
          facet_col = "Texture")
```

------------------------------------------------------------------------

## Main functions

| Function | Purpose |
|----|----|
| [`prepare_swrc_data()`](https://hugomachadorodrigues.github.io/soilFlux/reference/prepare_swrc_data.md) | Standardise raw soil data for modelling |
| [`fit_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/fit_swrc.md) | Train the CNN1D-PINN |
| [`predict_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc.md) | Predict θ at specific pF / head values |
| [`predict_swrc_dense()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_swrc_dense.md) | Predict full continuous SWRC curves |
| [`predict_theta_s()`](https://hugomachadorodrigues.github.io/soilFlux/reference/predict_theta_s.md) | Extract modelled saturated water content |
| [`evaluate_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/evaluate_swrc.md) | R², RMSE, MAE and the number of complete pairs on a test set |
| [`swrc_metrics()`](https://hugomachadorodrigues.github.io/soilFlux/reference/swrc_metrics.md) | Per-pedon regression metrics |
| [`norouzi_lambdas()`](https://hugomachadorodrigues.github.io/soilFlux/reference/norouzi_lambdas.md) | Default loss-weight configurations |
| [`build_residual_sets()`](https://hugomachadorodrigues.github.io/soilFlux/reference/build_residual_sets.md) | Physics collocation points |
| [`save_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/save_swrc_model.md) / [`load_swrc_model()`](https://hugomachadorodrigues.github.io/soilFlux/reference/load_swrc_model.md) | Persist and reload trained models |
| [`plot_swrc()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_swrc.md) | Continuous SWRC curve figure |
| [`plot_pred_obs()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_pred_obs.md) | Predicted vs. observed scatter |
| [`plot_swrc_metrics()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_swrc_metrics.md) | Metric comparison bar chart |
| [`plot_training_history()`](https://hugomachadorodrigues.github.io/soilFlux/reference/plot_training_history.md) | Training and validation loss curves |
| [`classify_texture()`](https://hugomachadorodrigues.github.io/soilFlux/reference/classify_texture.md) / [`texture_triangle()`](https://hugomachadorodrigues.github.io/soilFlux/reference/texture_triangle.md) | USDA texture classification |

Full reference:
[hugomachadorodrigues.github.io/soilFlux](https://hugomachadorodrigues.github.io/soilFlux/reference/index.html)

------------------------------------------------------------------------

## Citation

If you use soilFlux, please cite:

**Package:**

> Rodrigues, H. (2026). *soilFlux: Physics-Informed Neural Networks for
> Soil Water Retention Curves*. R package version 0.1.9.
> <https://doi.org/10.5281/zenodo.18990855>

The DOI above is the all-versions (“concept”) DOI, which always resolves
to the most recent archived release. To cite one exact version, use its
own fixed DOI from <https://doi.org/10.5281/zenodo.18990855>.

**Original architecture:**

> Norouzi, S., Pesch, C., Arthur, E., Norgaard, T., Moldrup, P., Greve,
> M. H., Beucher, A. M., Sadeghi, M., Zaresourmanabad, M., Tuller, M.,
> Iversen, B. V., & de Jonge, L. W. (2025). Physics-Informed Neural
> Networks for Estimating a Continuous Form of the Soil Water Retention
> Curve From Basic Soil Properties. *Water Resources Research*, 61(3),
> e2024WR038149. <https://doi.org/10.1029/2024WR038149>

``` r

citation("soilFlux")
```

------------------------------------------------------------------------

## License

MIT © 2026 Hugo Rodrigues

------------------------------------------------------------------------

Made with ❤️ by **Hugo Rodrigues**  ·  Physics-Informed ML for Soil
Science  
  
[![X /
Twitter](https://img.shields.io/badge/X-%23000000.svg?style=flat&logo=X&logoColor=white)](https://x.com/Hugo_MRodrigues "X / Twitter")
 
[![ORCID](https://img.shields.io/badge/ORCID-0000--0002--8070--8126-A6CE39?style=flat&logo=ORCID&logoColor=white)](https://orcid.org/0000-0002-8070-8126 "ORCID")
 
[![ResearchGate](https://img.shields.io/badge/ResearchGate-00CCBB?style=flat&logo=ResearchGate&logoColor=white)](https://www.researchgate.net/profile/Hugo-Rodrigues-12 "ResearchGate")
