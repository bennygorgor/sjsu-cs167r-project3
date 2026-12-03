# AI Use and Contributions

OpenAI Codex drafted and revised the R code and Quarto report, ran the analysis on the Complete Journey data, and checked the results and submission files. The requests below are paraphrased in English.

## 1. Interpreting the assignment

I asked Codex to read the instructor's Project 3 instructions and explain what I needed to do. Codex identified the unit of analysis as the household and explained the two time windows. January through September purchases supply customer features, and October through December purchases determine whether each household returned. The assignment calls for PCA to summarize behavior, K-means to identify customer segments, logistic regression to estimate return, and a defensible allocation of $1,000,000. The required files include a rendered Quarto report, R analysis code, and a README with reproduction instructions and the Git layout.

## 2. Implementing and explaining the analysis

I asked Codex to implement the assignment, run the analysis, and explain the purpose of each step. Codex wrote [the R script](analysis.R), drafted [the Quarto source](project_3_report.qmd), and rendered and checked [the HTML report](project_3_report.html).

| Step | How Codex helped and why the step matters |
| --- | --- |
| Construct the household data | Aggregated receipt lines into distinct baskets and assembled one row for each of the 2,446 households with a purchase by September 30. The features describe recency, visit frequency, spending, product breadth, and other purchase patterns. A separate fourth-quarter purchase flag provides the return outcome. |
| Summarize behavior with PCA | Scaled the behavioral inputs and interpreted the loadings. The first component captures purchase engagement and breadth. Four components explained 90.8% of the training-set variance and were used for clustering. |
| Choose and profile the clusters | Compared two through six clusters using within-cluster variation, silhouette, cluster sizes, and stability across starting points. The four-group solution distinguished recently active light shoppers from lapsed light shoppers, which supports different campaign actions. Codex helped name the segments using their observed behavior. |
| Fit and evaluate return models | Compared logistic models using original features, PCA scores, or original features plus cluster membership. The validation split guided model and cutoff selection, and the separate 490-household test split supported the final evaluation. The selected model had a test ROC-AUC of 0.876. Codex checked the confusion matrix, calibration, and differences in performance across segments. |
| Develop and verify the budget | Drafted segment-level actions and budget justifications, verified that the allocations total $1,000,000, and proposed randomized campaign tests to measure additional purchases and contribution margin after campaign costs. |

## 3. Comparing the budget strategies

I asked Codex to compare the plan in the report with an alternative that prioritizes core frequent shoppers. The report's plan puts the largest budget behind a test of complementary-category offers for established regulars. The alternative concentrates more spending on core shoppers to encourage additional visits or higher-margin purchases.

| Customer segment | Current plan | Core-shopper alternative |
| --- | ---: | ---: |
| Established regulars | $480,000 | $350,000 |
| Core frequent shoppers | $240,000 | $460,000 |
| Recently active light shoppers | $200,000 | $130,000 |
| Lapsed light shoppers | $80,000 | $60,000 |
| **Total** | **$1,000,000** | **$1,000,000** |

The current plan prioritizes a specific growth opportunity. Established regulars make up 38.8% of the cohort and shop in a median of nine departments, compared with 13 for core shoppers. Their repeat activity makes them a plausible group for testing cross-category offers. Core shoppers have the highest historical sales and a predicted return rate of 99.5%, so the current plan funds loyalty recognition and relevant reminders with limited discounting. It also gives the two light-shopping groups separate budgets to test a second-visit reminder and low-cost win-back outreach.

The core-shopper alternative gives more weight to protecting high-value relationships and increasing contribution margin among households that already shop frequently. The current plan spreads the testing budget across more distinct growth and reactivation opportunities. The allocations are planning decisions. Within-segment randomized tests would show which campaigns produce enough incremental margin to justify scaling.
