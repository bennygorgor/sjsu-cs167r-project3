# Math 167R · Project 3

This project uses 2017 Complete Journey receipt data to group households, estimate their probability of an October–December purchase, and propose a $1,000,000 marketing allocation. The 2,446-household observation cohort produced four actionable shopping segments. The largest budget envelope goes to established regulars for a controlled test of complementary-category offers.

## Files and Git layout

The project uses a single repository root. The analysis and report source share that directory so that `source("analysis.R")` resolves during rendering.

| Path | Role |
| --- | --- |
| `project_3_report.qmd` | Quarto source with narrative, tables, and figures |
| `analysis.R` | Data preparation, PCA, clustering, model validation, and budget logic |
| `project_3_report.html` | Standalone rendered HTML deliverable with embedded figures |
| `README.md` | Reproduction instructions and project overview |
| [`AI_USAGE.md`](AI_USAGE.md) | AI contributions, analysis steps, and budget strategy comparison |
| `.gitignore` | Excludes downloaded data and local editor or render working files |

The table lists the files to track. Commit the `.qmd` and updated HTML together when results change. Git excludes the local `.cache/` directory, which holds the downloaded transaction data. To set up version control from the extracted submission, run the following in the project directory.

```sh
git init
git add .gitignore AI_USAGE.md README.md analysis.R project_3_report.qmd project_3_report.html
```

## Reproduce the analysis

1. Install R and Quarto. RStudio Desktop is optional and includes Quarto for rendering from its editor. The reference run used R 4.5.2, Quarto 1.10.18, and `completejourney` 1.1.1.
2. Open an R session and install the required packages.

   ```r
   install.packages(c("completejourney", "dplyr", "cluster", "ggplot2", "scales", "rmarkdown"))
   ```

   `rmarkdown` installs `knitr` along with the R rendering dependencies.
3. Run these commands from the project directory. The first prints diagnostics and the second regenerates the HTML. In RStudio, the **Render** button provides an alternative to the second command.

   ```sh
   Rscript analysis.R
   quarto render project_3_report.qmd --to html
   ```

4. Open `project_3_report.html` in a browser. It can be viewed offline after rendering. The first run needs internet access for the full transaction download. Subsequent runs reuse `.cache/transactions.rds`. Set `COMPLETEJOURNEY_CACHE` to a different `.rds` path when sharing a local cache across runs.

## Analysis notes

- The observation window is January–September 2017. October–December transactions define return. Household splits are stratified by return status, with reproducible seeds for the split, k-means, and test AUC interval.
- The training split supplies imputation values, PCA rotations, cluster centers, and logistic coefficients. Model and cutoff selection use validation households. The report gives evaluation on the final held-out households.
- The proposed allocation totals exactly $1 million. The analysis estimates return under historical conditions. Campaign effects and profitable rollout size require randomized tests and current cost and margin data.
- Data source: [Complete Journey R package and user guide](https://bradleyboehmke.github.io/completejourney/articles/completejourney.html).
