#' @title USDA soil texture classification
#' @name texture
#' @description Classify soil samples into USDA texture classes from sand,
#'   silt, and clay percentages, and create texture triangle plots.
NULL

#' Classify soil texture according to the USDA system
#'
#' Returns the USDA texture class name for each row based on the sand, silt,
#' and clay fractions.  Inputs are expected in per-cent (0–100) and must sum
#' to approximately 100.
#'
#' @param sand Numeric vector: sand content (%).
#' @param silt Numeric vector: silt content (%).
#' @param clay Numeric vector: clay content (%).
#' @param tol  Tolerance for the 100 % sum check (default `1.0`).
#'
#' @return Character vector of USDA texture class names.  Returns `NA`
#'   for rows where values are missing or do not sum to approximately 100.
#'
#' @examples
#' classify_texture(sand = c(70, 20, 10, 40),
#'                 silt = c(15, 50, 30, 40),
#'                 clay = c(15, 30, 60, 20))
#'
#' @export
classify_texture <- function(sand, silt, clay, tol = 1.0) {
  n    <- max(length(sand), length(silt), length(clay))
  sand <- rep_len(as.numeric(sand), n)
  silt <- rep_len(as.numeric(silt), n)
  clay <- rep_len(as.numeric(clay), n)

  result <- character(n)
  for (i in seq_len(n)) {
    sa <- sand[i]; si <- silt[i]; cl <- clay[i]
    if (any(is.na(c(sa, si, cl)))) { result[i] <- NA_character_; next }
    if (abs(sa + si + cl - 100) > tol) { result[i] <- NA_character_; next }
    result[i] <- .usda_class(sa, si, cl)
  }
  result
}

#' @keywords internal
.usda_class <- function(sa, si, cl) {
  # Reference: USDA Soil Survey Manual (2017)
  if (cl >= 60)                                   return("Clay")
  if (cl >= 40 && si >= 40)                        return("Silty Clay")
  if (cl >= 35 && sa >= 45)                        return("Sandy Clay")
  if (cl >= 40)                                    return("Clay")
  if (cl >= 27 && cl < 40 && si >= 20 && si < 40) return("Clay Loam")
  if (cl >= 27 && cl < 40 && si >= 40)             return("Silty Clay Loam")
  if (cl >= 20 && cl < 35 && sa >= 45 && si < 15) return("Sandy Clay Loam")
  if (cl >= 7  && cl < 27 && si >= 28 && si < 50 && sa <= 52) return("Loam")
  if ((cl < 12  && si >= 80) || (cl >= 12 && si >= 50))       return("Silt Loam")
  if (cl < 12  && si >= 50 && si < 80)            return("Silt Loam")
  if (si >= 80 && cl < 12)                         return("Silt")
  if (sa >= 85 && cl < 10 && si < 15)              return("Sand")
  if (sa >= 70 && sa < 85 && cl < 15 && si < 30)  return("Loamy Sand")
  if (sa >= 70 && cl < 20 && si < 30)              return("Sandy Loam")
  if (sa >= 52 && si < 28 && cl >= 7 && cl < 20)  return("Sandy Loam")
  if (sa < 52  && cl < 27 && si < 28)              return("Loam")
  "Loam"    # fallback
}

#' Add texture classification column to a data frame
#'
#' @param df       A data frame.
#' @param sand_col Column name for sand (default `"sand_total"`).
#' @param silt_col Column name for silt (default `"silt"`).
#' @param clay_col Column name for clay (default `"clay"`).
#' @param out_col  Name of the output column (default `"Texture"`).
#'
#' @return The input data frame with an additional `out_col` column.
#'
#' @examples
#' df <- data.frame(sand_total = c(70, 20), silt = c(15, 50), clay = c(15, 30))
#' add_texture(df)
#'
#' @export
add_texture <- function(df,
                        sand_col = "sand_total",
                        silt_col = "silt",
                        clay_col = "clay",
                        out_col  = "Texture") {
  stopifnot(is.data.frame(df))
  for (col in c(sand_col, silt_col, clay_col)) {
    if (!(col %in% names(df)))
      rlang::abort(paste("Column not found:", col))
  }
  df[[out_col]] <- classify_texture(
    sand = df[[sand_col]],
    silt = df[[silt_col]],
    clay = df[[clay_col]]
  )
  df
}

#' Plot a soil texture triangle (ternary diagram)
#'
#' Creates a USDA texture triangle using a pure `ggplot2` ternary-to-Cartesian
#' projection (Clay at top, Sand at bottom-left, Silt at bottom-right).
#' USDA class boundaries, iso-composition gridlines, and class labels are
#' drawn automatically.  No external ternary-plot package is required.
#'
#' When `color_col` contains USDA texture class names the function
#' automatically applies a 12-class USDA-inspired colour palette; for any
#' other discrete or continuous variable the default `ggplot2` colour scale
#' is used.
#'
#' @param df         A data frame.
#' @param sand_col   Column name for sand (default `"sand_total"`).
#' @param silt_col   Column name for silt (default `"silt"`).
#' @param clay_col   Column name for clay (default `"clay"`).
#' @param color_col  Column name for colouring points (default `NULL` —
#'   points are drawn in a single steel-blue colour).
#' @param title      Plot title.
#' @param point_size Point size (default `3.5`).
#' @param alpha      Point transparency (default `0.85`).
#'
#' @return A `ggplot` object.
#'
#' @examples
#' df <- data.frame(sand_total = c(70, 20, 10, 40),
#'                  silt       = c(15, 50, 30, 40),
#'                  clay       = c(15, 30, 60, 20),
#'                  Texture    = c("Sandy Loam", "Silt Loam", "Clay", "Loam"))
#' texture_triangle(df, color_col = "Texture")
#'
#' @importFrom ggplot2 ggplot aes geom_path geom_point geom_text annotate
#'   scale_fill_manual guide_legend coord_equal labs theme_void theme
#'   element_text margin
#' @importFrom tibble tibble tribble
#' @importFrom purrr map_dfr
#' @export
texture_triangle <- function(df,
                             sand_col   = "sand_total",
                             silt_col   = "silt",
                             clay_col   = "clay",
                             color_col  = NULL,
                             title      = "Soil Texture Triangle",
                             point_size = 3.5,
                             alpha      = 0.85) {

  # ── Ternary → Cartesian (Clay = top, Sand = bottom-left, Silt = bottom-right)
  .t2c <- function(clay, sand, silt) {
    cl <- clay / 100; si <- silt / 100
    list(x = si + cl * 0.5, y = cl * sqrt(3) / 2)
  }

  # ── Triangle outline ────────────────────────────────────────────────────────
  tri_df <- tibble::tibble(
    x = c(0, 1, 0.5, 0),
    y = c(0, 0, sqrt(3) / 2, 0)
  )

  # ── Iso-composition gridlines (every 20 %) ──────────────────────────────────
  .make_gridline <- function(axis, val) {
    if (axis == "clay") { p1 <- .t2c(val, 100-val, 0);   p2 <- .t2c(val, 0, 100-val) }
    if (axis == "sand") { p1 <- .t2c(0, val, 100-val);   p2 <- .t2c(100-val, val, 0) }
    if (axis == "silt") { p1 <- .t2c(0, 100-val, val);   p2 <- .t2c(100-val, 0, val) }
    tibble::tibble(x = c(p1$x, p2$x), y = c(p1$y, p2$y), grp = paste0(axis, val))
  }
  grid_df <- purrr::map_dfr(
    c("clay", "sand", "silt"),
    function(ax) purrr::map_dfr(c(20, 40, 60, 80), ~ .make_gridline(ax, .x))
  )

  # ── USDA class boundary segments ────────────────────────────────────────────
  segs <- list(
    list(.t2c(40,60,0),  .t2c(40,0,60)),
    list(.t2c(35,65,0),  .t2c(35,45,20)),
    list(.t2c(27,73,0),  .t2c(27,20,53)),
    list(.t2c(27,20,53), .t2c(27,0,73)),
    list(.t2c(20,80,0),  .t2c(20,52,28)),
    list(.t2c(0,50,50),  .t2c(27,23,50)),
    list(.t2c(0,20,80),  .t2c(12,8,80)),
    list(.t2c(12,8,80),  .t2c(12,80,8)),
    list(.t2c(0,70,30),  .t2c(20,70,10)),
    list(.t2c(0,85,15),  .t2c(10,85,5)),
    list(.t2c(7,78,15),  .t2c(7,63,30)),
    list(.t2c(20,52,28), .t2c(7,63,30))
  )
  bnd_df <- purrr::map_dfr(seq_along(segs), function(i) {
    s <- segs[[i]]
    tibble::tibble(x = c(s[[1]]$x, s[[2]]$x),
                   y = c(s[[1]]$y, s[[2]]$y),
                   grp = as.character(i))
  })

  # ── Class label positions ────────────────────────────────────────────────────
  lbl_raw <- tibble::tribble(
    ~clay, ~sand, ~silt, ~label,
    60,    20,    20,    "Clay",
    47,     6,    47,    "Silty\nClay",
    42,    52,     6,    "Sandy\nClay",
    34,    10,    56,    "Silty Clay\nLoam",
    33,    32,    35,    "Clay\nLoam",
    27,    58,    15,    "Sandy Clay\nLoam",
    18,    41,    41,    "Loam",
    13,    65,    22,    "Sandy\nLoam",
    14,    12,    74,    "Silt\nLoam",
     6,     8,    86,    "Silt",
     6,    82,    12,    "Loamy\nSand",
     3,    92,     5,    "Sand"
  )
  lbl_cart <- purrr::map_dfr(seq_len(nrow(lbl_raw)), function(i) {
    pos <- .t2c(lbl_raw$clay[i], lbl_raw$sand[i], lbl_raw$silt[i])
    tibble::tibble(x = pos$x, y = pos$y, label = lbl_raw$label[i])
  })

  # ── Project data to Cartesian ────────────────────────────────────────────────
  si_vals   <- 100 - df[[clay_col]] - df[[sand_col]]
  proj      <- .t2c(df[[clay_col]], df[[sand_col]], si_vals)
  pts       <- df
  pts$.tx   <- proj$x
  pts$.ty   <- proj$y

  # ── USDA texture class colour palette ───────────────────────────────────────
  tex_pal <- c(
    "Sand"             = "#F5DEB3",
    "Loamy Sand"       = "#DEB887",
    "Sandy Loam"       = "#D2691E",
    "Loam"             = "#228B22",
    "Silt"             = "#98FB98",
    "Silt Loam"        = "#3CB371",
    "Sandy Clay Loam"  = "#FF8C00",
    "Clay Loam"        = "#DC143C",
    "Silty Clay Loam"  = "#9400D3",
    "Sandy Clay"       = "#FF4500",
    "Silty Clay"       = "#8B008B",
    "Clay"             = "#00008B"
  )

  # ── Base plot ────────────────────────────────────────────────────────────────
  p <- ggplot2::ggplot() +
    ggplot2::geom_path(data = grid_df,
                       ggplot2::aes(x = x, y = y, group = grp),
                       colour = "grey80", linewidth = 0.3) +
    ggplot2::geom_path(data = bnd_df,
                       ggplot2::aes(x = x, y = y, group = grp),
                       colour = "grey45", linewidth = 0.5) +
    ggplot2::geom_path(data = tri_df,
                       ggplot2::aes(x = x, y = y),
                       colour = "black", linewidth = 0.9) +
    ggplot2::geom_text(data = lbl_cart,
                       ggplot2::aes(x = x, y = y, label = label),
                       size = 2.3, colour = "grey20", lineheight = 0.85)

  # ── Data points ──────────────────────────────────────────────────────────────
  if (!is.null(color_col)) {
    p <- p + ggplot2::geom_point(
      data    = pts,
      mapping = ggplot2::aes(x = .tx, y = .ty, fill = .data[[color_col]]),
      shape = 21, size = point_size, alpha = alpha, colour = "white", stroke = 0.4
    )
    # Auto-apply USDA palette when all values are recognised texture class names
    vals <- unique(as.character(pts[[color_col]]))
    if (all(vals[!is.na(vals)] %in% names(tex_pal))) {
      p <- p + ggplot2::scale_fill_manual(
        values = tex_pal,
        name   = color_col,
        drop   = TRUE,
        guide  = ggplot2::guide_legend(ncol = 1)
      )
    }
  } else {
    p <- p + ggplot2::geom_point(
      data    = pts,
      mapping = ggplot2::aes(x = .tx, y = .ty),
      shape = 21, fill = "steelblue", size = point_size, alpha = alpha,
      colour = "white", stroke = 0.4
    )
  }

  # ── Corner labels and theme ──────────────────────────────────────────────────
  p +
    ggplot2::annotate("text", x = 0,   y = -0.05,
                      label = "Sand", size = 4.5, fontface = "bold") +
    ggplot2::annotate("text", x = 1,   y = -0.05,
                      label = "Silt", size = 4.5, fontface = "bold") +
    ggplot2::annotate("text", x = 0.5, y = sqrt(3) / 2 + 0.05,
                      label = "Clay", size = 4.5, fontface = "bold") +
    ggplot2::coord_equal(clip = "off") +
    ggplot2::labs(title = title) +
    ggplot2::theme_void(base_size = 12) +
    ggplot2::theme(
      plot.title      = ggplot2::element_text(face = "bold", size = 12,
                                               hjust = 0.5,
                                               margin = ggplot2::margin(b = 8)),
      legend.position = "right",
      plot.margin     = ggplot2::margin(15, 5, 25, 5)
    )
}
