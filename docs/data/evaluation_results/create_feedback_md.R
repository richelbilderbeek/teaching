#!/usr/bin/env Rscript
#
# Show the feedback collected by collect_feedback.R as a Markdown table
#
# Usage:
#
#   Rscript create_feedback_md.R [feedback.csv] [feedback.md]

# Feedback contains non-ASCII characters, e.g. 'ö', so use UTF-8
if (!l10n_info()$`UTF-8`) {
  for (utf8_locale in c("C.UTF-8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", utf8_locale)))) break
  }
}

args <- commandArgs(trailingOnly = TRUE)
csv_filename <- if (length(args) >= 1) args[1] else "feedback.csv"
md_filename <- if (length(args) >= 2) args[2] else "feedback.md"

#' Make text safe to put in a cell of a Markdown table
to_cell <- function(text) {
  text <- ifelse(is.na(text), "", text)
  text <- gsub("\\s+", " ", trimws(text))
  text <- gsub("\\", "\\\\", text, fixed = TRUE)
  text <- gsub("|", "\\|", text, fixed = TRUE)
  text <- gsub("<", "&lt;", text, fixed = TRUE)
  gsub(">", "&gt;", text, fixed = TRUE)
}

feedback <- read.csv(csv_filename, encoding = "UTF-8")

sources <- ifelse(
  is.na(feedback$url) | feedback$url == "",
  "",
  paste0("[Source](", gsub(" ", "%20", feedback$url), ")")
)
rows <- paste(
  "|",
  to_cell(feedback$course_date), "|",
  to_cell(feedback$course_name), "|",
  to_cell(feedback$feedback_type), "|",
  to_cell(feedback$feedback), "|",
  sources, "|"
)

lines <- c(
  "# Feedback",
  "",
  "Feedback of learners, as collected by",
  "[`collect_feedback.R`](collect_feedback.R).",
  "The raw data is in [`feedback.csv`](feedback.csv).",
  "",
  "<!-- markdown-link-check-disable -->",
  "",
  "| Date | Course | Type | Feedback | URL |",
  "| --- | --- | --- | --- | --- |",
  rows,
  "",
  "<!-- markdown-link-check-enable -->"
)
writeLines(enc2utf8(lines), md_filename, useBytes = TRUE)
message("Wrote ", nrow(feedback), " rows to ", md_filename)
