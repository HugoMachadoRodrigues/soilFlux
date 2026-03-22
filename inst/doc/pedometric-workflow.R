## ----setup, include=FALSE-----------------------------------------------------
knitr::opts_chunk$set(
  collapse  = TRUE,
  comment   = "#>",
  eval      = FALSE,
  fig.align = "center"
)

## ----pkgs---------------------------------------------------------------------
# # CRAN
# install.packages(c("soilDB", "aqp", "dplyr", "tidyr", "ggplot2"))
# 
# # soilFlux (GitHub / CRAN)
# # remotes::install_github("HugoMachadoRodrigues/soilFlux")

## ----libs---------------------------------------------------------------------
# library(soilFlux)
# library(soilDB)   # USDA NRCS data access
# library(aqp)      # Algorithms for Quantitative Pedology
# library(dplyr)
# library(tidyr)
# library(ggplot2)

## ----fetch--------------------------------------------------------------------
# # Download all KSSL pedons described in North Carolina.
# # returnMorphologicData = FALSE keeps only lab measurements (faster).
# nc_spc <- fetchKSSL(state = "NC", returnMorphologicData = FALSE)
# 
# # How many pedons and horizons?
# cat("Pedons  :", length(nc_spc), "\n")
# cat("Horizons:", nrow(horizons(nc_spc)), "\n")

## ----inspect------------------------------------------------------------------
# h <- horizons(nc_spc)
# 
# # Key columns we will use
# cols_show <- c(
#   "pedon_key",           # profile ID
#   "hzn_desgn",           # horizon designation (A, B, C …)
#   "hzn_top", "hzn_bot",  # depth interval (cm)
#   "sand", "silt", "clay",# texture fractions (%)
#   "db_od",               # bulk density, oven-dry (g cm⁻³)
#   "oc",                  # organic carbon (%)
#   "w6clod",              # θ at  6 kPa  (~  61 cm head)
#   "w3cld",               # θ at 33 kPa  (~ 337 cm head) — field capacity
#   "w15l2"                # θ at 1500 kPa (~15 300 cm head) — wilting point
# )
# 
# head(h[, intersect(cols_show, names(h))], 8)

## ----std-depths---------------------------------------------------------------
# # GlobalSoilMap / ISRIC standard depth intervals (cm)
# std_tops <- c(  0,  5, 15, 30,  60)
# std_bots <- c(  5, 15, 30, 60, 100)
# depth_labels <- paste0(std_tops, "-", std_bots)  # "0-5", "5-15", …

## ----harmonise-fn-------------------------------------------------------------
# #' Harmonise horizon properties to a target depth interval
# #'
# #' @param hz  data.frame of horizons for ONE profile
# #' @param top,bot  target interval boundaries (cm)
# #' @param vars  character vector of column names to average
# #' @return named numeric vector, or NA if no overlap
# harmonise_interval <- function(hz, top, bot, vars) {
#   # Overlap between each horizon and the target interval
#   overlap <- pmin(hz$hzn_bot, bot) - pmax(hz$hzn_top, top)
#   overlap  <- pmax(overlap, 0)
# 
#   if (sum(overlap, na.rm = TRUE) == 0) return(setNames(rep(NA_real_, length(vars)), vars))
# 
#   sapply(vars, function(v) {
#     vals <- hz[[v]]
#     ok   <- !is.na(vals) & overlap > 0
#     if (!any(ok)) return(NA_real_)
#     weighted.mean(vals[ok], overlap[ok])
#   })
# }

## ----harmonise----------------------------------------------------------------
# soil_vars <- c("sand", "silt", "clay", "db_od", "oc")
# ret_vars  <- c("w6clod", "w3cld", "w15l2")    # water retention columns
# 
# # Harmonise all profiles × all depth intervals
# harmonised <- h %>%
#   group_by(pedon_key) %>%
#   group_modify(function(hz, key) {
#     purrr::map2_dfr(std_tops, std_bots, function(top, bot) {
#       sv <- harmonise_interval(hz, top, bot, soil_vars)
#       rv <- harmonise_interval(hz, top, bot, ret_vars)
#       tibble::tibble(
#         depth     = paste0(top, "-", bot),
#         sand      = sv["sand"],
#         silt      = sv["silt"],
#         clay      = sv["clay"],
#         bd        = sv["db_od"],
#         soc       = sv["oc"],
#         w_6kpa    = rv["w6clod"],
#         w_33kpa   = rv["w3cld"],
#         w_1500kpa = rv["w15l2"]
#       )
#     })
#   }) %>%
#   ungroup() %>%
#   rename(PEDON_ID = pedon_key)
# 
# cat("Harmonised rows:", nrow(harmonised), "\n")  # profiles × 5 depths

## ----plot-harmonised----------------------------------------------------------
# # Sand content by depth interval — do we see the expected vertical gradient?
# ggplot(harmonised, aes(x = sand, y = depth)) +
#   ggridges::geom_density_ridges(fill = "sandybrown", alpha = 0.7) +
#   labs(title = "Sand content by standard depth (NC KSSL)",
#        x = "Sand (%)", y = "Depth interval") +
#   theme_minimal()

## ----ret-long-----------------------------------------------------------------
# # Matric-head lookup (kPa → cm water, h = P / ρg)
# head_lookup <- c(
#   w_6kpa    =     61.2,   # 6 kPa
#   w_33kpa   =    336.7,   # 33 kPa
#   w_1500kpa = 15300.0    # 1 500 kPa
# )
# 
# retention_long <- harmonised %>%
#   pivot_longer(
#     cols      = starts_with("w_"),
#     names_to  = "tension_code",
#     values_to = "water_content"
#   ) %>%
#   mutate(matric_head = head_lookup[tension_code]) %>%
#   select(-tension_code) %>%
#   filter(!is.na(water_content))
# 
# cat("Retention rows:", nrow(retention_long), "\n")

## ----texture------------------------------------------------------------------
# retention_long <- add_texture(retention_long, sand_col = "sand")
# 
# # How many profiles per texture class?
# retention_long %>%
#   distinct(PEDON_ID, Texture) %>%
#   count(Texture, sort = TRUE)

## ----prepare------------------------------------------------------------------
# swrc_df <- prepare_swrc_data(
#   retention_long,
#   depth_col = "depth",
#   fix_bd    = TRUE,    # converts kg m⁻³ → g cm⁻³ if median(bd) > 10
#   fix_theta = TRUE     # converts % → m³ m⁻³  if max(theta) > 1.5
# )
# 
# glimpse(swrc_df)

## ----split--------------------------------------------------------------------
# set.seed(2025)
# ids     <- unique(swrc_df$PEDON_ID)
# tr_ids  <- sample(ids, floor(0.70 * length(ids)))
# val_ids <- sample(setdiff(ids, tr_ids), floor(0.15 * length(ids)))
# te_ids  <- setdiff(ids, c(tr_ids, val_ids))
# 
# train_df <- swrc_df[swrc_df$PEDON_ID %in% tr_ids,  ]
# val_df   <- swrc_df[swrc_df$PEDON_ID %in% val_ids, ]
# test_df  <- swrc_df[swrc_df$PEDON_ID %in% te_ids,  ]
# 
# cat(sprintf("Train: %d profiles | Val: %d | Test: %d\n",
#             length(tr_ids), length(val_ids), length(te_ids)))

## ----fit----------------------------------------------------------------------
# fit <- fit_swrc(
#   train_df   = train_df,
#   x_inputs   = c("clay", "silt", "bd_gcm3", "soc", "Depth_num"),
#   val_df     = val_df,
#   epochs     = 80,
#   batch_size = 256,
#   lambdas    = norouzi_lambdas("norouzi"),
#   verbose    = TRUE
# )

## ----history------------------------------------------------------------------
# plot_training_history(fit)

## ----evaluate-----------------------------------------------------------------
# m <- evaluate_swrc(fit, test_df)
# print(m)

## ----metrics-depth------------------------------------------------------------
# swrc_metrics_by_group(fit, test_df, group_cols = "Depth_label")

## ----metrics-texture----------------------------------------------------------
# swrc_metrics_by_group(fit, test_df, group_cols = "Texture")

## ----swrc-curves--------------------------------------------------------------
# # Dense predictions (500 pF points per sample)
# dense <- predict_swrc_dense(fit, newdata = test_df, n_points = 500)
# 
# # Select a subset of texture classes for a readable plot
# selected_tex <- c("Sandy Loam", "Loam", "Clay Loam", "Clay")
# dense_sub  <- dense[dense$Texture   %in% selected_tex, ]
# obs_sub    <- test_df[test_df$Texture %in% selected_tex, ]
# 
# plot_swrc(
#   pred_curves  = dense_sub,
#   obs_points   = obs_sub,
#   obs_col      = "theta_n",
#   facet_row    = "Depth_label",
#   facet_col    = "Texture",
#   line_colour  = "steelblue4",
#   point_colour = "black",
#   point_size   = 1.5
# )

## ----pred-obs-----------------------------------------------------------------
# pred_vals <- predict_swrc(fit, test_df)
# 
# pred_df <- data.frame(
#   theta_n         = test_df$theta_n,
#   theta_predicted = pred_vals,
#   Depth_label     = test_df$Depth_label,
#   Texture         = test_df$Texture
# )
# 
# plot_pred_obs(pred_df, group_col = "Depth_label")

## ----vertical-profile---------------------------------------------------------
# # Pick a single well-characterised pedon from the test set
# pid <- test_df %>%
#   count(PEDON_ID) %>%
#   filter(n == max(n)) %>%
#   slice(1) %>%
#   pull(PEDON_ID)
# 
# pedon_df <- test_df[test_df$PEDON_ID == pid, ]
# 
# # Predict at FC and WP matric heads
# fc_df <- pedon_df %>% mutate(matric_head = 336.7)
# wp_df <- pedon_df %>% mutate(matric_head = 15300)
# 
# # One unique row per depth is enough for prediction
# fc_pred <- predict_swrc(fit, distinct(fc_df, Depth_num, .keep_all = TRUE))
# wp_pred <- predict_swrc(fit, distinct(wp_df, Depth_num, .keep_all = TRUE))
# 
# depth_mids <- sort(unique(pedon_df$Depth_num))
# 
# profile_df <- data.frame(
#   depth_mid = rep(depth_mids, 2),
#   theta     = c(fc_pred, wp_pred),
#   Variable  = rep(c("Field capacity (33 kPa)", "Wilting point (1500 kPa)"),
#                   each = length(depth_mids))
# )
# 
# ggplot(profile_df, aes(x = theta, y = depth_mid, colour = Variable)) +
#   geom_path(linewidth = 1) +
#   geom_point(size = 3) +
#   scale_y_reverse(
#     breaks = depth_mids,
#     labels = depth_labels
#   ) +
#   scale_colour_manual(values = c("steelblue", "tomato3")) +
#   labs(
#     title  = paste("Vertical water retention profile — pedon", pid),
#     x      = expression(theta ~ (m^3 ~ m^{-3})),
#     y      = "Depth interval (cm)",
#     colour = NULL
#   ) +
#   theme_minimal(base_size = 13) +
#   theme(legend.position = "bottom")

## ----save---------------------------------------------------------------------
# save_swrc_model(fit, dir = "./models", name = "nc_kssl_v1")
# 
# # Reload in a future session
# fit2   <- load_swrc_model("./models", "nc_kssl_v1")
# pred2  <- predict_swrc(fit2, test_df)

