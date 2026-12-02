# Project 3. Run from the directory containing this script.
suppressPackageStartupMessages({
  library(dplyr)
  library(ggplot2)
})

read_transactions <- function() {
  cache <- Sys.getenv("COMPLETEJOURNEY_CACHE", file.path(".cache", "transactions.rds"))
  if (file.exists(cache)) {
    transactions <- readRDS(cache)
  } else {
    options(timeout = max(getOption("timeout"), 180L))
    transactions <- completejourney::get_transactions()
    if (!is.data.frame(transactions) || nrow(transactions) != 1469307L) {
      stop("The full Complete Journey download failed. Check connectivity and rerun.")
    }
    dir.create(dirname(cache), recursive = TRUE, showWarnings = FALSE)
    saveRDS(transactions, cache)
  }
  stopifnot(is.data.frame(transactions), nrow(transactions) == 1469307L)
  transactions
}

build_households <- function(transactions) {
  start <- as.Date("2017-01-01")
  cutoff <- as.Date("2017-10-01")
  end <- as.Date("2018-01-01")
  tx <- transactions |>
    transmute(household_id, basket_id, product_id, sales_value, quantity,
              coupon = coupon_disc > 0 | coupon_match_disc > 0,
              date = as.Date(transaction_timestamp, tz = "America/New_York"))
  stopifnot(!anyNA(tx$date), min(tx$date) == start, max(tx$date) == end - 1L)
  purchases <- filter(tx, quantity > 0, date >= start, date < end)
  observation <- filter(purchases, date < cutoff)
  returned <- filter(purchases, date >= cutoff) |> distinct(household_id)
  product_lookup <- completejourney::products |>
    transmute(product_id, department = na_if(trimws(department), ""))
  stopifnot(!anyDuplicated(product_lookup$product_id))
  lines <- left_join(observation, product_lookup, by = "product_id")
  baskets <- lines |>
    group_by(household_id, basket_id) |>
    summarise(date = max(date), basket_sales = sum(sales_value),
              coupon_basket = any(coupon), .groups = "drop")
  basket_features <- baskets |>
    group_by(household_id) |>
    summarise(recency = as.integer(cutoff - 1L - max(date)),
              frequency = n(), monetary = sum(basket_sales),
              avg_basket = mean(basket_sales), coupon_share = mean(coupon_basket),
              recent_share = mean(date >= as.Date("2017-07-01")), .groups = "drop")
  product_features <- lines |>
    group_by(household_id) |>
    summarise(product_diversity = n_distinct(product_id),
              department_count = n_distinct(department, na.rm = TRUE),
              labeled_sales = sum(sales_value[!is.na(department)]),
              grocery_sales = sum(sales_value[department %in% "GROCERY"]),
              .groups = "drop")
  demographics <- completejourney::demographics |>
    transmute(household_id,
              household_size = as.integer(sub("+", "", as.character(household_size),
                                               fixed = TRUE)))
  stopifnot(!anyDuplicated(demographics$household_id))
  households <- basket_features |>
    left_join(product_features, by = "household_id") |>
    left_join(demographics, by = "household_id") |>
    mutate(retained = as.integer(household_id %in% returned$household_id),
           grocery_share = if_else(labeled_sales > 0, grocery_sales / labeled_sales, NA_real_),
           log_recency = log1p(recency), log_frequency = log1p(frequency),
           log_monetary = log1p(monetary), log_avg_basket = log1p(avg_basket),
           log_product_diversity = log1p(product_diversity),
           size_missing = as.integer(is.na(household_size))) |>
    select(-labeled_sales, -grocery_sales) |>
    arrange(household_id)
  stopifnot(!anyDuplicated(households$household_id), all(households$frequency > 0),
            all(households$recency >= 0), all(households$recency < 273),
            all(abs(households$avg_basket * households$frequency - households$monetary) < 1e-8))
  audit <- data.frame(raw_lines = nrow(tx), observation_lines = nrow(observation),
                      holdout_lines = sum(purchases$date >= cutoff),
                      holdout_only = sum(!returned$household_id %in% households$household_id),
                      department_match = mean(!is.na(lines$department)),
                      grocery_share_missing = sum(is.na(households$grocery_share)),
                      demographics_missing = sum(households$size_missing))
  list(households = households, audit = audit)
}

split_households <- function(retained) {
  set.seed(167)
  group <- character(length(retained))
  for (indices in split(seq_along(retained), retained)) {
    shuffled <- sample(indices)
    n_train <- floor(0.60 * length(indices))
    n_validation <- floor(0.20 * length(indices))
    group[shuffled] <- rep(c("Train", "Validation", "Test"),
                           c(n_train, n_validation, length(indices) - n_train - n_validation))
  }
  group
}

adjusted_rand <- function(first, second) {
  counts <- table(first, second)
  pairs <- function(x) sum(x * (x - 1) / 2)
  row_pairs <- pairs(rowSums(counts))
  column_pairs <- pairs(colSums(counts))
  expected <- row_pairs * column_pairs / pairs(sum(counts))
  (pairs(counts) - expected) / ((row_pairs + column_pairs) / 2 - expected)
}

fit_clusters <- function(scores, train_rows) {
  train_scores <- scores[train_rows, , drop = FALSE]
  train_dist <- dist(train_scores)
  k_values <- 2:6
  solutions <- lapply(k_values, function(k) {
    runs <- lapply(seq_len(8), function(seed) {
      set.seed(1000L * k + seed)
      kmeans(train_scores, centers = k, nstart = 20, iter.max = 100)
    })
    best <- runs[[which.min(vapply(runs, function(x) x$tot.withinss, numeric(1)))]]
    ari <- combn(seq_along(runs), 2, function(i) {
      adjusted_rand(runs[[i[1]]]$cluster, runs[[i[2]]]$cluster)
    })
    sizes <- sort(as.integer(table(best$cluster)), decreasing = TRUE)
    list(fit = best, metrics = data.frame(
      k = k, wss = best$tot.withinss,
      silhouette = mean(cluster::silhouette(best$cluster, train_dist)[, "sil_width"]),
      smallest_share = min(sizes) / nrow(train_scores),
      median_ari = median(ari), min_ari = min(ari), sizes = paste(sizes, collapse = " / ")
    ))
  })
  diagnostics <- bind_rows(lapply(solutions, function(x) x$metrics))
  diagnostics$wss_drop <- c(NA_real_, -diff(diagnostics$wss) / head(diagnostics$wss, -1))
  list(diagnostics = diagnostics, solutions = solutions)
}

assign_clusters <- function(scores, centers) {
  squared_distances <- vapply(seq_len(nrow(centers)), function(i) {
    rowSums(sweep(scores, 2, centers[i, ], "-")^2)
  }, numeric(nrow(scores)))
  max.col(-squared_distances, ties.method = "first")
}

safe_divide <- function(numerator, denominator) {
  if (denominator == 0) NA_real_ else numerator / denominator
}

roc_auc <- function(observed, probability) {
  n_pos <- sum(observed == 1L)
  n_neg <- sum(observed == 0L)
  if (!n_pos || !n_neg) return(NA_real_)
  ranks <- rank(probability, ties.method = "average")
  (sum(ranks[observed == 1L]) - n_pos * (n_pos + 1) / 2) / (n_pos * n_neg)
}

classification <- function(observed, probability, cutoff) {
  predicted <- as.integer(probability >= cutoff)
  tp <- sum(observed == 1L & predicted == 1L)
  tn <- sum(observed == 0L & predicted == 0L)
  fp <- sum(observed == 0L & predicted == 1L)
  fn <- sum(observed == 1L & predicted == 0L)
  c(tp = tp, tn = tn, fp = fp, fn = fn,
    sensitivity = safe_divide(tp, tp + fn), specificity = safe_divide(tn, tn + fp),
    precision = safe_divide(tp, tp + fp), accuracy = (tp + tn) / length(observed),
    churn_precision = safe_divide(tn, tn + fn))
}

threshold_curve <- function(observed, probability) {
  thresholds <- sort(unique(c(0, 0.5, probability, 1)))
  measures <- t(vapply(thresholds, function(cutoff) {
    classification(observed, probability, cutoff)[c("sensitivity", "specificity")]
  }, numeric(2)))
  data.frame(cutoff = thresholds, sensitivity = measures[, 1], specificity = measures[, 2],
             youden = rowSums(measures) - 1)
}

model_vif <- function(fit) {
  design <- model.matrix(fit)[, -1, drop = FALSE]
  values <- vapply(seq_len(ncol(design)), function(i) {
    residuals <- lm.fit(cbind(1, design[, -i, drop = FALSE]), design[, i])$residuals
    sum((design[, i] - mean(design[, i]))^2) / sum(residuals^2)
  }, numeric(1))
  data.frame(term = colnames(design), vif = values) |> arrange(desc(vif))
}

segment_plan <- function(profile) {
  value_order <- profile$cluster[order(profile$monetary, decreasing = TRUE)]
  light <- filter(profile, cluster %in% tail(value_order, 2)) |> arrange(recency)
  plan <- data.frame(
    cluster = c(value_order[1:2], light$cluster),
    segment = c("Core frequent shoppers", "Established regulars", "Recently active light shoppers",
                "Lapsed light shoppers"),
    action = c("Loyalty recognition and tailored reminders",
               "Test complementary-category offers with margin limits",
               "Test a second-visit reminder and a capped incentive",
               "Trial a low-cost win-back email with a contact cap"),
    allocation = c(240000, 480000, 200000, 80000),
    rationale = c("Highest historical sales and very strong return. Protect the relationship with limited discounting.",
                  "Meaningful spend and room to expand basket breadth. Largest test envelope for incremental sales.",
                  "Low sales but recent activity. Test whether a timely prompt builds a repeat shopping habit.",
                  "Long inactivity and low observed value. Keep exposure small until the trial shows positive lift."),
    stringsAsFactors = FALSE
  )
  stopifnot(nrow(profile) == 4L, !anyDuplicated(plan$cluster), sum(plan$allocation) == 1000000)
  left_join(plan, profile, by = "cluster") |>
    mutate(budget_share = allocation / sum(allocation))
}

fit_retention <- function(households, pc_names) {
  train <- filter(households, split == "Train")
  validation <- filter(households, split == "Validation")
  test <- filter(households, split == "Test")
  raw_terms <- c("log_recency", "log_frequency", "log_avg_basket", "department_count",
                 "coupon_share", "grocery_share", "recent_share", "size_filled", "size_missing")
  terms <- list("Behavior + size" = raw_terms,
                "PC scores + size" = c(pc_names, "size_filled", "size_missing"),
                "Behavior + size + cluster" = c(raw_terms, "cluster_factor"))
  models <- lapply(terms, function(x) {
    glm(reformulate(x, "retained"), family = binomial(), data = train)
  })
  stopifnot(all(vapply(models, function(fit) fit$converged && !anyNA(coef(fit)), logical(1))))
  candidate_scores <- function(data) {
    estimates <- lapply(models, predict, newdata = data, type = "response")
    estimates[["Prevalence baseline"]] <- rep(mean(train$retained), nrow(data))
    bind_rows(lapply(names(estimates), function(name) {
      p <- estimates[[name]]
      data.frame(model = name, auc = roc_auc(data$retained, p),
                 brier = mean((data$retained - p)^2))
    }))
  }
  val_metrics <- candidate_scores(validation)
  candidates <- filter(val_metrics, model != "Prevalence baseline")
  selected_name <- candidates$model[which.min(candidates$brier)]
  selected <- models[[selected_name]]
  validation_p <- predict(selected, newdata = validation, type = "response")
  curve <- threshold_curve(validation$retained, validation_p)
  best_threshold <- curve |> arrange(desc(youden), desc(specificity)) |> slice(1L)
  cutoff <- best_threshold$cutoff
  test$p_return <- predict(selected, newdata = test, type = "response")
  stopifnot(all(is.finite(test$p_return)), all(test$p_return >= 0 & test$p_return <= 1))
  rates <- bind_rows(lapply(c(cutoff, 0.5, 0), function(t) {
    as.data.frame(as.list(classification(test$retained, test$p_return, t)))
  })) |> mutate(rule = c("Validation cutoff", "0.50 cutoff", "Always predict return"),
               cutoff = c(cutoff, 0.5, 0), .before = 1)
  set.seed(801)
  event_indices <- split(seq_len(nrow(test)), test$retained)
  auc_draws <- replicate(1000L, {
    ids <- unlist(lapply(event_indices, function(i) sample(i, replace = TRUE)), use.names = FALSE)
    roc_auc(test$retained[ids], test$p_return[ids])
  })
  calibration <- test |>
    mutate(bin = ntile(p_return, 5)) |>
    group_by(bin) |>
    summarise(n = n(), mean_predicted = mean(p_return), observed = mean(retained), .groups = "drop")
  segment_metrics <- test |>
    group_by(cluster) |>
    summarise(n = n(), non_returners = sum(retained == 0L), actual_return = mean(retained),
              predicted_return = mean(p_return), auc = roc_auc(retained, p_return),
              sensitivity = classification(retained, p_return, cutoff)[["sensitivity"]],
              specificity = classification(retained, p_return, cutoff)[["specificity"]],
              .groups = "drop")
  list(selected_name = selected_name, cutoff = cutoff, threshold_curve = curve,
       scores = as.numeric(predict(selected, newdata = households, type = "response")),
       metrics = left_join(val_metrics, candidate_scores(test), by = "model",
                           suffix = c("_validation", "_test")),
       rates = rates, test = test, auc_interval = quantile(auc_draws, c(0.025, 0.975)),
       calibration = calibration, segment_metrics = segment_metrics,
       vif = lapply(models, model_vif))
}

run_analysis <- function() {
  chosen_k <- 4L
  built <- build_households(read_transactions())
  households <- built$households
  households$split <- split_households(households$retained)
  train_rows <- households$split == "Train"
  size_median <- median(households$household_size[train_rows], na.rm = TRUE)
  grocery_median <- median(households$grocery_share[train_rows], na.rm = TRUE)
  households <- households |>
    mutate(size_filled = coalesce(as.numeric(household_size), size_median),
           grocery_share = coalesce(grocery_share, grocery_median))
  pca_vars <- c("log_recency", "log_frequency", "log_monetary", "log_product_diversity",
                "department_count", "coupon_share", "grocery_share", "recent_share")
  pca <- prcomp(households[train_rows, pca_vars], center = TRUE, scale. = TRUE)
  # Keep the signs cited in the report consistent across R builds.
  anchor_features <- c("log_monetary", "recent_share", "coupon_share", "grocery_share")
  axes <- seq_along(anchor_features)
  anchor_rows <- match(anchor_features, rownames(pca$rotation))
  axis_signs <- c(1, -1, -1, 1) * sign(pca$rotation[cbind(anchor_rows, axes)])
  pca$rotation[, axes] <- sweep(pca$rotation[, axes], 2, axis_signs, "*")
  pca$x[, axes] <- sweep(pca$x[, axes], 2, axis_signs, "*")
  variance <- pca$sdev^2 / sum(pca$sdev^2)
  n_pc <- which(cumsum(variance) >= 0.80)[1]
  pc_names <- colnames(pca$rotation)[seq_len(n_pc)]
  scores <- predict(pca, newdata = households[pca_vars])[, pc_names, drop = FALSE]
  comparisons <- fit_clusters(scores, train_rows)
  candidate_profiles <- bind_rows(lapply(3:5, function(k) {
    fit <- comparisons$solutions[[match(k, comparisons$diagnostics$k)]]$fit
    households[train_rows, ] |>
      mutate(cluster = fit$cluster) |>
      group_by(cluster) |>
      summarise(customers = n(), recency = median(recency), monetary = median(monetary),
                coupon = median(coupon_share), .groups = "drop") |>
      mutate(k = k, .before = 1)
  }))
  selected_fit <- comparisons$solutions[[match(chosen_k, comparisons$diagnostics$k)]]$fit
  cluster_id <- assign_clusters(scores, selected_fit$centers)
  stopifnot(all(cluster_id[train_rows] == selected_fit$cluster))
  households <- bind_cols(households, as.data.frame(scores)) |>
    mutate(cluster = cluster_id, cluster_factor = factor(cluster_id))
  model <- fit_retention(households, pc_names)
  households$p_return <- model$scores
  profile <- households |>
    group_by(cluster) |>
    summarise(customers = n(), share = n() / nrow(households), recency = median(recency),
              frequency = median(frequency), monetary = median(monetary),
              basket = median(avg_basket), departments = median(department_count),
              product_diversity = median(product_diversity), coupon = median(coupon_share),
              recent_share = median(recent_share), grocery = median(grocery_share),
              pc1 = mean(PC1), pc2 = mean(PC2), observed = mean(retained),
              predicted = mean(p_return), .groups = "drop")
  list(households = households, audit = built$audit, pca = pca,
       explained = data.frame(pc = seq_along(variance), variance = variance,
                              cumulative = cumsum(variance)), n_pc = n_pc,
       k = chosen_k, diagnostics = comparisons$diagnostics, candidate_profiles = candidate_profiles,
       profile = profile,
       plan = segment_plan(profile), model = model)
}

if (sys.nframe() == 0L) {
  result <- run_analysis()
  print(result$audit)
  print(result$diagnostics)
  print(result$candidate_profiles)
  print(result$model$metrics)
  print(result$model$rates)
  print(select(result$plan, segment, customers, predicted, allocation, budget_share))
}
