# =============================================================================
# Generate man/figures/pred_obs.png -- the performance figure on the README
#
# This is the ONLY figure in the package drawn from real soil data rather than
# from swrc_example, so it is the only one that cannot be reproduced from the
# repository alone. It needs the outputs of the accompanying article's analysis
# scripts (p01 and p02), which are archived at
# https://doi.org/10.5281/zenodo.24659443 and write to a directory outside this
# package. Point PTF_LDM_DIR at that directory:
#
#   Sys.setenv(PTF_LDM_DIR = "/path/to/ptf-ldm-build")
#   source("data-raw/make_pred_obs_figure.R")
#
# The test set rebuilt here is the article's PRIMARY analysis set: horizons
# whose measured curve rises by no more than MONO_TOL, held-out pedons only.
# Reproducing the article exactly depends on that filter -- without it the
# figure is drawn on 2,876 observations instead of 2,616 and every statistic
# printed on it changes.
#
# Output: man/figures/pred_obs.png
# =============================================================================

suppressPackageStartupMessages({
  library(soilFlux); library(ggplot2)
})

B <- Sys.getenv("PTF_LDM_DIR",
                unset = file.path(path.expand("~"), "ptf-ldm-build"))
MOD      <- file.path(B, "models")
MONO_TOL <- 0.02        # the article's primary-set filter, from p02
X_INPUTS <- c("sand", "silt", "clay", "soc", "bd_gcm3")

need <- c(file.path(B, c("ldm_long.rds", "ldm_split.rds")),
          file.path(MOD, c("ldm_M1.weights.h5", "ldm_M1_meta.rds")))
missing <- need[!file.exists(need)]
if (length(missing))
  stop("cannot draw: ", length(missing), " input(s) missing, first is ",
       missing[1], "\n  run p01 and p02 of the analysis archive first, and ",
       "set PTF_LDM_DIR.", call. = FALSE)

# --- rebuild the article's test set ------------------------------------------
long  <- readRDS(file.path(B, "ldm_long.rds"))
split <- readRDS(file.path(B, "ldm_split.rds"))
long$depth_label <- sprintf("%g-%g", long$hzn_top, long$hzn_bot)

dat <- prepare_swrc_data(
  long,
  x_cols = c(PEDON_ID = "pedon_key", sand = "sand", silt = "silt",
             clay = "clay", soc = "oc", bd = "bd",
             matric_head = "matric_head", water_content = "theta",
             depth = "depth_label"),
  depth_col = "depth_label", fix_bd = FALSE, fix_theta = FALSE)

dat$set      <- split$set[match(dat$PEDON_ID, split$pedon_key)]
dat$max_rise <- long$max_rise
stopifnot(!any(is.na(dat$set)))

te <- dat[dat$max_rise <= MONO_TOL & dat$set == "test", , drop = FALSE]

# --- predict with the model the article reports -------------------------------
fit  <- load_swrc_model(dir = MOD, name = "ldm_M1")
pred <- as.numeric(predict_swrc(fit, te))

ok   <- is.finite(te$theta_n) & is.finite(pred)
obs  <- te$theta_n[ok]; pred <- pred[ok]
r2   <- 1 - sum((obs - pred)^2) / sum((obs - mean(obs))^2)
rmse <- sqrt(mean((pred - obs)^2))
mae  <- mean(abs(pred - obs))
n    <- length(obs)
message(sprintf("n = %d | R2 = %.4f | RMSE = %.4f | MAE = %.4f",
                n, r2, rmse, mae))

# --- draw ---------------------------------------------------------------------
df  <- data.frame(obs = obs, pred = pred, pF = te$pF[ok])
lim <- c(0, 0.60)
l1  <- sprintf("R² = %.3f    RMSE = %.3f    MAE = %.3f", r2, rmse, mae)
l2  <- sprintf("%s measurements · %d held-out pedons · pF %.1f–%.1f",
               format(n, big.mark = ","), length(unique(te$PEDON_ID[ok])),
               min(df$pF), max(df$pF))

p <- ggplot(df, aes(obs, pred)) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed",
              colour = "grey30", linewidth = 0.45) +
  geom_point(aes(colour = pF), size = 1.5, alpha = 0.6, stroke = 0) +
  scale_colour_viridis_c(option = "mako", direction = -1,
                         begin = 0.08, end = 0.78,
                         name = "pF\n(log₁₀ cm)") +
  annotate("text", x = 0.012, y = 0.588, hjust = 0, vjust = 1,
           label = l1, size = 3.9, colour = "grey15", fontface = "bold") +
  annotate("text", x = 0.012, y = 0.552, hjust = 0, vjust = 1,
           label = l2, size = 3.2, colour = "grey35") +
  annotate("text", x = 0.566, y = 0.583, hjust = 1, vjust = 1,
           label = "1:1", size = 3.2, colour = "grey45", fontface = "italic") +
  scale_x_continuous(breaks = seq(0, 0.6, 0.2)) +
  scale_y_continuous(breaks = seq(0, 0.6, 0.2)) +
  coord_equal(xlim = lim, ylim = lim, expand = FALSE) +
  labs(x = expression(paste("observed ", theta, "  (", m^3, " ", m^-3, ")")),
       y = expression(paste("predicted ", theta, "  (", m^3, " ", m^-3, ")"))) +
  theme_minimal(base_size = 12) +
  theme(panel.grid.minor = element_blank(),
        panel.grid.major = element_line(colour = "grey93", linewidth = 0.3),
        panel.border = element_rect(colour = "grey75", fill = NA,
                                    linewidth = 0.4),
        legend.key.height = unit(1.0, "cm"),
        legend.title = element_text(size = 9, lineheight = 1.1),
        axis.title = element_text(size = 10),
        plot.margin = margin(6, 6, 6, 6))

ggsave("man/figures/pred_obs.png", p, width = 6.2, height = 4.8, dpi = 140,
       bg = "white")
message("wrote man/figures/pred_obs.png (",
        file.info("man/figures/pred_obs.png")$size, " bytes)")
