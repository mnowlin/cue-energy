# Party-based analyses for the R&R (Environmental Politics, FENP-2026-0506).
# Main groups are all Democrats and all Republicans (leaners included) rather
# than liberal Democrats / conservative Republicans (see reviews/revision-plan.md).
# Renewables = wind + solar + hydro. Objects defined here are intended to replace
# the ideology x party objects in scripts/manuscript-setup.R once the text is
# revised. Paths are project-relative.

library(tidyverse)
library(survey)
library(flextable)

party_data <- read.csv("data/cueEnergyDataWeighted.csv")

# --- Analysis variables ------------------------------------------------------
party_df <- party_data |>
  mutate(
    treatment = case_when(
      trump.cue   == 1 ~ "Trump",
      climate.cue == 1 ~ "Climate",
      control     == 1 ~ "Control"
    ) |> factor(levels = c("Control", "Climate", "Trump")),
    party = factor(party3, levels = c("Democrat", "Republican", "Independent")),
    pid.strength = factor(pid.strength, levels = c("Strong", "Weak", "Leaner", "Independent")),
    pid7.f      = factor(pid7),
    ideology.f  = factor(ideology),
    alloc.renew = alloc.wind + alloc.solar + alloc.hydro,
    wt.equal    = 1,
    # Pre-treatment Trump trust (0-10): about half the sample is at 0
    trust.trump = case_when(
      trust.president == 0 ~ "None (0)",
      trust.president <= 6 ~ "Some (1-6)",
      trust.president >= 7 ~ "High (7-10)"
    ) |> factor(levels = c("None (0)", "Some (1-6)", "High (7-10)")),
    # Speeders: under 30% of the median completion time
    speeder = time.taken.seconds < 0.3 * median(time.taken.seconds, na.rm = TRUE)
  )

outcomes <- c("Fossil Fuels" = "alloc.fossil", "Renewables" = "alloc.renew",
              "Nuclear" = "alloc.nuclear", "Wind" = "alloc.wind",
              "Solar" = "alloc.solar", "Hydro" = "alloc.hydro")

# Main design uses the original weights raked on demographics and party ID;
# demographic-only weights (age, sex, race, college; party ID was measured
# post-treatment) and the unweighted design are robustness checks
design_main <- svydesign(ids = ~1, weights = ~weight,      data = party_df)
design_demo <- svydesign(ids = ~1, weights = ~weight.demo, data = party_df)
design_unwt <- svydesign(ids = ~1, weights = ~wt.equal,    data = party_df)

partisans <- function(des) subset(des, party %in% c("Democrat", "Republican"))

# --- Contrast helper ---------------------------------------------------------
# Linear contrast between two cells of a fitted svyglm, using the design df.
# `cells` is a data frame of covariate values; a and b index its rows.
# Covariates in the model but not in `cells` (e.g., demographic controls) are
# filled with a constant; they enter additively, so they cancel in every contrast.
fill_cells <- function(mod, cells) {
  for (v in setdiff(all.vars(delete.response(terms(mod))), names(cells))) cells[[v]] <- 0
  cells
}

cell_contrast <- function(mod, cells, a, b) {
  X    <- model.matrix(delete.response(terms(mod)), data = fill_cells(mod, cells),
                       xlev = mod$xlevels)
  cvec <- X[a, ] - X[b, ]
  est  <- as.numeric(cvec %*% coef(mod))
  se   <- sqrt(as.numeric(cvec %*% vcov(mod) %*% cvec))
  df   <- degf(mod$survey.design)
  tibble(estimate = est, se = se,
         conf.low = est - qt(0.975, df) * se,
         conf.high = est + qt(0.975, df) * se,
         p.value = 2 * pt(-abs(est / se), df))
}

# Difference of two contrasts (e.g., change in the partisan gap)
diff_contrast <- function(mod, cells, a1, b1, a2, b2) {
  X    <- model.matrix(delete.response(terms(mod)), data = fill_cells(mod, cells),
                       xlev = mod$xlevels)
  cvec <- (X[a1, ] - X[b1, ]) - (X[a2, ] - X[b2, ])
  est  <- as.numeric(cvec %*% coef(mod))
  se   <- sqrt(as.numeric(cvec %*% vcov(mod) %*% cvec))
  df   <- degf(mod$survey.design)
  tibble(estimate = est, se = se,
         conf.low = est - qt(0.975, df) * se,
         conf.high = est + qt(0.975, df) * se,
         p.value = 2 * pt(-abs(est / se), df))
}

# --- Main models: outcome ~ party * treatment --------------------------------
fit_party_models <- function(des, rhs = "party * treatment") {
  map(outcomes, \(y) svyglm(as.formula(paste(y, "~", rhs)),
                            design = partisans(des)))
}

party_cells <- expand_grid(
  party     = factor(c("Democrat", "Republican"), levels = levels(party_df$party)),
  treatment = factor(c("Control", "Climate", "Trump"), levels = levels(party_df$treatment))
)
cell <- function(p, t) which(party_cells$party == p & party_cells$treatment == t)

# Within-party treatment effects (tests H1-H4), partisan gaps, and gap changes
party_effects <- function(models) {
  imap_dfr(models, function(mod, src) {
    within <- expand_grid(party = c("Democrat", "Republican"),
                          comparison = c("Climate - Control", "Trump - Control", "Trump - Climate")) |>
      mutate(res = map2(party, comparison, \(p, cmp) {
        trts <- str_split_1(cmp, " - ")
        cell_contrast(mod, party_cells, cell(p, trts[1]), cell(p, trts[2]))
      })) |>
      unnest(res) |>
      mutate(type = "Within-party effect")

    gaps <- tibble(party = "Rep - Dem", comparison = c("Control", "Climate", "Trump")) |>
      mutate(res = map(comparison, \(t) cell_contrast(mod, party_cells,
                                                      cell("Republican", t), cell("Democrat", t)))) |>
      unnest(res) |>
      mutate(type = "Partisan gap")

    # Change in the Rep - Dem gap across conditions (party x treatment interaction)
    gap_change <- tibble(party = "Rep - Dem",
                         comparison = c("Climate - Control", "Trump - Control", "Trump - Climate")) |>
      mutate(res = map(comparison, \(cmp) {
        trts <- str_split_1(cmp, " - ")
        diff_contrast(mod, party_cells,
                      cell("Republican", trts[1]), cell("Democrat", trts[1]),
                      cell("Republican", trts[2]), cell("Democrat", trts[2]))
      })) |>
      unnest(res) |>
      mutate(type = "Change in partisan gap")

    bind_rows(within, gaps, gap_change) |> mutate(source = src)
  }) |>
    relocate(source, type)
}

models_main <- fit_party_models(design_main)
models_demo <- fit_party_models(design_demo)
models_unwt <- fit_party_models(design_unwt)

effects_main <- party_effects(models_main)
effects_demo <- party_effects(models_demo)
effects_unwt <- party_effects(models_unwt)

# Demographic controls (pre-treatment), as in the original robustness checks
models_ctrl  <- fit_party_models(design_main, "party * treatment + age + male + white + edu + inc")
effects_ctrl <- party_effects(models_ctrl)

# Predicted mix by party x condition (for the consolidated results figure)
pred_party <- imap_dfr(models_main, function(mod, src) {
  p    <- predict(mod, newdata = party_cells, se.fit = TRUE)
  crit <- qt(0.975, degf(mod$survey.design))
  party_cells |>
    mutate(source = src, fit = as.numeric(p), se = SE(p),
           conf.low = fit - crit * se, conf.high = fit + crit * se)
})

# --- Heterogeneity by partisan strength --------------------------------------
# Within each party: outcome ~ treatment * pid.strength (strong / weak / leaner)
strength_cells <- expand_grid(
  treatment    = factor(c("Control", "Climate", "Trump"), levels = levels(party_df$treatment)),
  pid.strength = factor(c("Strong", "Weak", "Leaner"), levels = levels(party_df$pid.strength))
)

effects_strength <- expand_grid(party = c("Democrat", "Republican"),
                                source = c("Fossil Fuels", "Renewables", "Nuclear")) |>
  mutate(res = map2(party, source, function(p, src) {
    des <- subset(design_main, party == p & !is.na(pid.strength))
    mod <- svyglm(as.formula(paste(outcomes[[src]], "~ treatment * pid.strength")), design = des)
    expand_grid(pid.strength = c("Strong", "Weak", "Leaner"),
                comparison = c("Climate - Control", "Trump - Control")) |>
      mutate(res = map2(pid.strength, comparison, \(s, cmp) {
        trts <- str_split_1(cmp, " - ")
        a <- which(strength_cells$treatment == trts[1] & strength_cells$pid.strength == s)
        b <- which(strength_cells$treatment == trts[2] & strength_cells$pid.strength == s)
        cell_contrast(mod, strength_cells, a, b)
      })) |>
      unnest(res)
  })) |>
  unnest(res)

# --- Heterogeneity by pre-treatment Trump trust ------------------------------
# trust.president precedes the cues, so it is a pre-treatment moderator that is
# immune to the post-treatment concern about party ID (R3), and a rough proxy
# for prior exposure to / agreement with Trump's energy position (R2)
trust_cells <- expand_grid(
  treatment   = factor(c("Control", "Climate", "Trump"), levels = levels(party_df$treatment)),
  trust.trump = factor(levels(party_df$trust.trump), levels = levels(party_df$trust.trump))
)

effects_trust <- tibble(source = c("Fossil Fuels", "Renewables", "Nuclear")) |>
  mutate(res = map(source, function(src) {
    mod <- svyglm(as.formula(paste(outcomes[[src]], "~ treatment * trust.trump")),
                  design = subset(design_main, !is.na(trust.trump)))
    expand_grid(trust.trump = levels(party_df$trust.trump),
                comparison = c("Climate - Control", "Trump - Control")) |>
      mutate(res = map2(trust.trump, comparison, \(g, cmp) {
        trts <- str_split_1(cmp, " - ")
        a <- which(trust_cells$treatment == trts[1] & trust_cells$trust.trump == g)
        b <- which(trust_cells$treatment == trts[2] & trust_cells$trust.trump == g)
        cell_contrast(mod, trust_cells, a, b)
      })) |>
      unnest(res)
  })) |>
  unnest(res)

# --- Robustness: excluding speeders ------------------------------------------
effects_nospeed <- party_effects(fit_party_models(subset(design_main, !speeder)))

# --- Post-treatment checks: party ID and Trump approval by condition ---------
# Party ID, strength, and ideology were asked after the cues; if the cues moved
# them, their distributions would differ across randomized conditions
posttreat_balance <- tibble(
  variable = c("Party (Democrat, Republican, Independent)", "Party × strength (7-point)", "Ideology (7-point)"),
  formula  = c("~ party + treatment", "~ pid7.f + treatment", "~ ideology.f + treatment")
) |>
  mutate(test = map(formula, \(f) svychisq(as.formula(f), design = design_unwt)),
         statistic = map_dbl(test, \(t) unname(t$statistic)),
         p.value   = map_dbl(test, \(t) t$p.value)) |>
  select(-test)

# Trump approval (1-7, post-treatment) by condition within party
approval_models <- map(c(Democrat = "Democrat", Republican = "Republican"), \(p)
  svyglm(trump.approval ~ treatment, design = subset(design_main, party == p)))
approval_by_condition <- imap_dfr(approval_models, \(mod, p)
  broom::tidy(mod, conf.int = TRUE) |> filter(term != "(Intercept)") |> mutate(party = p))

# Pre-treatment Trump trust should also be balanced (randomization check)
trust_balance <- svyglm(trust.president ~ treatment, design = design_unwt)

# --- Group sizes for inline reporting ----------------------------------------
n_dem <- sum(party_df$party == "Democrat",   na.rm = TRUE)
n_rep <- sum(party_df$party == "Republican", na.rm = TRUE)
n_speeders <- sum(party_df$speeder & party_df$party %in% c("Democrat", "Republican"), na.rm = TRUE)

# =============================================================================
# Figure data
# =============================================================================
main_sources <- c("Fossil Fuels", "Renewables", "Nuclear")
cmp_labels   <- c("Trump - Control"   = "Trump cue vs. control",
                  "Climate - Control" = "Climate cue vs. control",
                  "Trump - Climate"   = "Trump cue vs. climate cue")

# fig-effects: within-party effects of each cue (main results figure)
effects_plot_df <- effects_main |>
  filter(type == "Within-party effect", source %in% main_sources) |>
  mutate(
    source     = factor(source, levels = main_sources),
    party      = factor(paste0(party, "s"), levels = c("Democrats", "Republicans")),
    comparison = factor(cmp_labels[comparison], levels = rev(cmp_labels)),
    sig        = if_else(p.value < 0.05, "p < .05", "n.s.")
  )

# fig-cueModels: mean agreement with each cue statement by party, within the
# condition that saw it (manipulation check; no cross-condition comparison)
cue_questions <- c(
  Trump   = "Trump cue: increase fossil fuels and\ndecrease renewables (1 = strongly oppose)",
  Climate = "Climate cue: increase renewables to\naddress climate change (1 = strongly disagree)"
)

cue_agree <- imap_dfr(cue_questions, function(lab, trt) {
  des <- subset(partisans(design_main), treatment == trt)
  est <- svyby(~renewables.opinion, ~party, des, svymean, na.rm = TRUE)
  ci  <- confint(est, df = degf(des))
  tibble(cue = lab, party = paste0(as.character(est$party), "s"),
         mean = coef(est), conf.low = ci[, 1], conf.high = ci[, 2])
}) |>
  mutate(cue   = factor(cue, levels = rev(cue_questions)),
         party = factor(party, levels = c("Democrats", "Republicans")))

# fig-mixchange: predicted preferred share minus the current share shown to
# respondents (2024 mix: 58% fossil, 22% wind + solar + hydro, 18% nuclear)
current_mix <- c("Fossil Fuels" = 58, "Renewables" = 22, "Nuclear" = 18)

change_party <- pred_party |>
  filter(source %in% main_sources) |>
  mutate(
    existing   = current_mix[source],
    change_fit = fit - existing,
    change_lwr = conf.low - existing,
    change_upr = conf.high - existing,
    source     = factor(source, levels = main_sources),
    party      = factor(paste0(party, "s"), levels = c("Democrats", "Republicans"))
  )

# =============================================================================
# Supplement tables
# =============================================================================
stars_for <- function(p) case_when(p < 0.001 ~ "***", p < 0.01 ~ "**",
                                   p < 0.05 ~ "*", p < 0.10 ~ "†", TRUE ~ "")
fmt_cell  <- function(est, se, p) sprintf("%.1f (%.1f)%s", est, se, stars_for(p))

table_note <- function(...) paste(
  ...,
  "Cell entries are differences in the predicted preferred share (percentage points),",
  "with design-based standard errors in parentheses.",
  "*** p < 0.001, ** p < 0.01, * p < 0.05, † p < 0.10."
)

# Grouped flextable: `tbl` has a `group` column (section rows), a `row` label
# column, and one column per estimate.
rr_flextable <- function(tbl, note, first_width = 2.2) {
  n_cols <- ncol(tbl) - 1
  as_grouped_data(tbl, groups = "group") |>
    as_flextable(hide_grouplabel = TRUE) |>
    set_header_labels(row = "") |>
    bold(i = ~ !is.na(group), part = "body") |>
    align(j = 1, align = "left", part = "all") |>
    align(j = 2:n_cols, align = "center", part = "all") |>
    bold(part = "header") |>
    fontsize(size = 8, part = "all") |>
    padding(padding = 2, part = "all") |>
    add_footer_lines(values = paste("Note:", note)) |>
    fontsize(size = 7, part = "footer") |>
    italic(part = "footer") |>
    set_table_properties(layout = "fixed") |>
    width(j = 1, width = first_width) |>
    width(j = 2:n_cols, width = (6.3 - first_width) / (n_cols - 1))
}

# Full results of the main models: within-party effects, partisan gaps, and
# changes in the partisan gap (party x condition interactions)
effects_table <- function(eff, srcs) {
  groups <- c("Democrats: effect of cue", "Republicans: effect of cue",
              "Partisan gap (Republicans − Democrats)",
              "Change in partisan gap (Republicans − Democrats)")
  eff |>
    filter(source %in% srcs) |>
    mutate(
      group = case_when(
        type == "Within-party effect" ~ paste0(party, "s: effect of cue"),
        type == "Partisan gap"        ~ groups[3],
        TRUE                          ~ groups[4]
      ),
      row  = if_else(type == "Partisan gap", paste(comparison, "condition"),
                     cmp_labels[comparison]),
      cell = fmt_cell(estimate, se, p.value)
    ) |>
    select(group, row, source, cell) |>
    pivot_wider(names_from = source, values_from = cell) |>
    select(group, row, all_of(srcs)) |>
    mutate(group = factor(group, levels = groups)) |>
    arrange(group) |>
    mutate(group = as.character(group))
}

main_model_note <- paste(
  "Estimates from survey-weighted linear models (outcome ~ party × condition)",
  "using weights raked to age, sex, race, education, and party identification.",
  "Democrats and Republicans include leaners."
)

make_effects_main_flextable <- function() {
  rr_flextable(effects_table(effects_main, main_sources),
               table_note(main_model_note,
                          "Renewables = wind + solar + hydropower."))
}

make_effects_sources_flextable <- function() {
  rr_flextable(effects_table(effects_main, c("Wind", "Solar", "Hydro")),
               table_note(main_model_note))
}

# Within-party effects across specifications
robust_specs <- list(
  "Main"                 = effects_main,
  "Demographic weights"  = effects_demo,
  "Unweighted"           = effects_unwt,
  "Demographic controls" = effects_ctrl,
  "Excluding speeders"   = effects_nospeed
)

robust_table <- imap_dfr(robust_specs, \(eff, spec) mutate(eff, spec = spec)) |>
  filter(type == "Within-party effect", source %in% main_sources) |>
  mutate(group = factor(source, levels = main_sources),
         row   = paste0(party, "s: ", cmp_labels[comparison]),
         cell  = fmt_cell(estimate, se, p.value)) |>
  select(group, row, spec, cell) |>
  pivot_wider(names_from = spec, values_from = cell) |>
  arrange(group) |>
  mutate(group = as.character(group))

make_robust_flextable <- function() {
  rr_flextable(
    robust_table,
    table_note(
      "Within-party effects of each cue from linear models of outcome ~ party × condition.",
      "Main: weights raked to age, sex, race, education, and party identification.",
      "Demographic weights: raked to age, sex, race, and education only.",
      "Unweighted: no survey weights.",
      "Demographic controls: main weights, adding age, sex, race, education, and income.",
      sprintf("Excluding speeders: main weights, dropping the %d partisans who finished in under 30%% of the median time.", n_speeders)
    ),
    first_width = 1.9
  )
}

# Heterogeneity by partisan strength (within each party)
make_strength_flextable <- function() {
  tbl <- effects_strength |>
    mutate(group = paste0(party, "s"),
           row   = paste0(pid.strength, ": ", cmp_labels[comparison]),
           cell  = fmt_cell(estimate, se, p.value)) |>
    select(group, row, source, cell) |>
    pivot_wider(names_from = source, values_from = cell)
  rr_flextable(tbl, table_note(
    "Estimates from survey-weighted linear models of outcome ~ condition × partisan strength,",
    "estimated separately for Democrats and Republicans with the main weights.",
    "Strong = identify completely with the party; Weak = identify somewhat or slightly; Leaner = independents who lean toward the party."
  ))
}

# Heterogeneity by pre-treatment trust in the president (all respondents)
make_trust_flextable <- function() {
  tbl <- effects_trust |>
    mutate(group = paste("Trust in the president:", trust.trump),
           row   = cmp_labels[comparison],
           cell  = fmt_cell(estimate, se, p.value)) |>
    select(group, row, source, cell) |>
    pivot_wider(names_from = source, values_from = cell)
  rr_flextable(tbl, table_note(
    "Estimates from survey-weighted linear models of outcome ~ condition × trust,",
    "using all respondents and the main weights. Trust in the president (0–10) was measured before the cues."
  ))
}

# Post-treatment checks: party ID/ideology balance, Trump approval, and
# pre-treatment trust across conditions
posttreat_table <- bind_rows(
  posttreat_balance |>
    transmute(Measure = variable, Test = "Rao–Scott χ² (F) across conditions",
              Estimate = sprintf("%.2f", statistic), p = p.value),
  approval_by_condition |>
    transmute(Measure = paste0("Trump approval (1–7), ", party, "s"),
              Test = paste(str_remove(term, "treatment"), "vs. control"),
              Estimate = sprintf("%.2f", estimate), p = p.value),
  broom::tidy(trust_balance) |>
    filter(term != "(Intercept)") |>
    transmute(Measure = "Trust in the president (0–10, pre-treatment)",
              Test = paste(str_remove(term, "treatment"), "vs. control"),
              Estimate = sprintf("%.2f", estimate), p = p.value)
) |>
  mutate(`p-value` = sprintf("%.3f", p)) |>
  select(-p)

make_posttreat_flextable <- function() {
  posttreat_table |>
    flextable() |>
    align(j = 1:2, align = "left", part = "all") |>
    align(j = 3:4, align = "center", part = "all") |>
    bold(part = "header") |>
    fontsize(size = 8, part = "all") |>
    padding(padding = 3, part = "all") |>
    add_footer_lines(values = paste(
      "Note: Party identification, partisan strength, ideology, and Trump approval were",
      "measured after the cues; trust in the president was measured before them.",
      "χ² tests are unweighted design-based tests of independence between each measure and condition.",
      "Approval and trust rows are differences in means from linear models (approval: main weights, within party;",
      "trust: unweighted, all respondents)."
    )) |>
    fontsize(size = 7, part = "footer") |>
    italic(part = "footer") |>
    set_table_properties(layout = "fixed") |>
    width(j = 1, width = 2.4) |>
    width(j = 2, width = 2.1) |>
    width(j = 3:4, width = 0.8)
}

# =============================================================================
# Inline helpers for the manuscript text
# =============================================================================
# party is "Democrat" or "Republican"; cmp is "Trump - Control",
# "Climate - Control", or "Trump - Climate"; cond is "Control", "Climate", or
# "Trump". Numbers are rounded to one decimal unless noted.
fmt_p   <- function(p) if (p < 0.001) "p < 0.001" else sprintf("p = %.3f", p)
fmt_num <- function(x, digits = 1) sprintf("%.*f", digits, x)

eff_row <- function(src, party, cmp, eff = effects_main)
  eff[eff$type == "Within-party effect" & eff$source == src &
        eff$party == party & eff$comparison == cmp, ]

# "8.5 percentage points (p < 0.001)"; abs = TRUE drops the sign
eff <- function(src, party, cmp, abs = TRUE, eff = effects_main) {
  r <- eff_row(src, party, cmp, eff)
  est <- if (abs) base::abs(r$estimate) else r$estimate
  sprintf("%s percentage points (%s)", fmt_num(est), fmt_p(r$p.value))
}
eff_est <- function(src, party, cmp, abs = TRUE, eff = effects_main) {
  r <- eff_row(src, party, cmp, eff)
  fmt_num(if (abs) base::abs(r$estimate) else r$estimate)
}
eff_p <- function(src, party, cmp, eff = effects_main) fmt_p(eff_row(src, party, cmp, eff)$p.value)

# Partisan gap (Republicans - Democrats) within a condition, absolute value
gap_est <- function(src, cond) {
  r <- effects_main[effects_main$type == "Partisan gap" & effects_main$source == src &
                      effects_main$comparison == cond, ]
  fmt_num(base::abs(r$estimate))
}

# Change in the partisan gap across conditions, absolute value with p-value
gap_chg <- function(src, cmp) {
  r <- effects_main[effects_main$type == "Change in partisan gap" & effects_main$source == src &
                      effects_main$comparison == cmp, ]
  sprintf("%s percentage points (%s)", fmt_num(base::abs(r$estimate)), fmt_p(r$p.value))
}
# p-value alone for a change in the partisan gap, e.g. "0.053"
gap_chg_p <- function(src, cmp) {
  r <- effects_main[effects_main$type == "Change in partisan gap" & effects_main$source == src &
                      effects_main$comparison == cmp, ]
  if (r$p.value < 0.001) "< 0.001" else sprintf("%.3f", r$p.value)
}

# Predicted preferred share (whole percent) and change from the current mix
pred_share <- function(src, party, cond) {
  fmt_num(pred_party$fit[pred_party$source == src & pred_party$party == party &
                           pred_party$treatment == cond], 0)
}
mix_change <- function(src, party, cond, abs = TRUE) {
  x <- change_party$change_fit[change_party$source == src &
                                 change_party$party == paste0(party, "s") &
                                 change_party$treatment == cond]
  fmt_num(if (abs) base::abs(x) else x)
}
# Number of group x condition x source changes whose 95% CI excludes zero
n_mix_sig   <- sum(change_party$change_lwr > 0 | change_party$change_upr < 0)
n_mix_total <- nrow(change_party)

# Mean agreement with a cue statement (1-5)
cue_mean <- function(trt, party) {
  fmt_num(cue_agree$mean[cue_agree$cue == cue_questions[[trt]] &
                           cue_agree$party == paste0(party, "s")], 2)
}

# Heterogeneity and robustness estimates
strength_eff <- function(party, src, strength, cmp = "Trump - Control") {
  r <- effects_strength[effects_strength$party == party & effects_strength$source == src &
                          effects_strength$pid.strength == strength &
                          effects_strength$comparison == cmp, ]
  sprintf("%s percentage points (%s)", fmt_num(r$estimate), fmt_p(r$p.value))
}
trust_eff <- function(src, group, cmp = "Trump - Control") {
  r <- effects_trust[effects_trust$source == src & effects_trust$trust.trump == group &
                       effects_trust$comparison == cmp, ]
  sprintf("%s percentage points (%s)", fmt_num(r$estimate), fmt_p(r$p.value))
}
# Smallest within-party p-value for nuclear, floored to 2 decimals ("all p > x")
nuc_min_p <- sprintf("%.2f", floor(100 * min(effects_main$p.value[
  effects_main$source == "Nuclear" & effects_main$type == "Within-party effect"])) / 100)

# --- Console summary when run directly ---------------------------------------
if (sys.nframe() == 0) {
  fmt <- function(df) df |> mutate(across(where(is.numeric), \(x) round(x, 3)))
  cat("\n== Main effects (demographic + party ID weights, all partisans) ==\n")
  print(fmt(filter(effects_main, source %in% c("Fossil Fuels", "Renewables", "Nuclear"))) |> select(-se), n = Inf)
  cat("\n== Within-party effects: demographic-only weights ==\n")
  print(fmt(filter(effects_demo, type == "Within-party effect", source %in% c("Fossil Fuels", "Renewables", "Nuclear"))) |> select(-se), n = Inf)
  cat("\n== Within-party effects: unweighted ==\n")
  print(fmt(filter(effects_unwt, type == "Within-party effect", source %in% c("Fossil Fuels", "Renewables", "Nuclear"))) |> select(-se), n = Inf)
  cat("\n== Within-party effects: excluding speeders ==\n")
  print(fmt(filter(effects_nospeed, type == "Within-party effect", source %in% c("Fossil Fuels", "Renewables", "Nuclear"))) |> select(-se), n = Inf)
  cat("\n== Effects by partisan strength ==\n")
  print(fmt(effects_strength) |> select(-se), n = Inf)
  cat("\n== Effects by pre-treatment Trump trust ==\n")
  print(fmt(effects_trust) |> select(-se), n = Inf)
  cat("\n== Post-treatment balance (party ID, ideology) ==\n")
  print(fmt(posttreat_balance))
  cat("\n== Trump approval by condition (vs control) ==\n")
  print(fmt(approval_by_condition) |> select(party, term, estimate, p.value))
  cat("\n== Pre-treatment Trump trust by condition ==\n")
  print(fmt(broom::tidy(trust_balance)))
}
