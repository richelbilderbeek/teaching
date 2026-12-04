#!/usr/bin/env Rscript
#
# Summarize the feedback collected by collect_feedback.R per teacher,
# using the free tier of the Google Gemini API
#
# Requires the environment variable GEMINI_API_KEY.
# Create a free key at https://aistudio.google.com/apikey
# Set the environment variable GEMINI_MODEL to use another model.
#
# How it works:
#
#  1. The feedback is split into chunks, each chunk is summarized per teacher
#  2. These summaries are merged into one summary per teacher
#
# Teachers are determined from the names in the feedback.
#
# Usage:
#
#   Rscript summarize_feedback.R [feedback.csv] [summary.md]

library(httr)
library(jsonlite)

# Feedback contains non-ASCII characters, e.g. 'ö', so use UTF-8
if (!l10n_info()$`UTF-8`) {
  for (utf8_locale in c("C.UTF-8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", utf8_locale)))) break
  }
}

args <- commandArgs(trailingOnly = TRUE)
csv_filename <- if (length(args) >= 1) args[1] else "feedback.csv"
md_filename <- if (length(args) >= 2) {
  args[2]
} else {
  "evaluation_results_summary.md"
}

gemini_model <- Sys.getenv("GEMINI_MODEL", unset = "gemini-3.5-flash-lite")

# Maximum number of characters of feedback per request
max_chunk_size <- 60000

context <- paste(
  "You analyse course evaluations of the teacher Richèl Bilderbeek.",
  "Richèl taught all these courses, sometimes together with other teachers.",
  "Each line is the feedback of one learner, as",
  "'[course name, course date, feedback type] feedback'.",
  "Feedback that names no teacher is about the course in general,",
  "which reflects on Richèl as he taught all courses.",
  "Use the spelling 'Richèl' for Richèl Bilderbeek."
)

#' Ask Gemini a question. Retries if the rate limit is reached
ask_gemini <- function(prompt) {
  url <- paste0(
    "https://generativelanguage.googleapis.com/v1beta/models/",
    gemini_model, ":generateContent"
  )
  body <- list(contents = list(list(parts = list(list(text = prompt)))))
  for (attempt in 1:5) {
    response <- httr::POST(
      url,
      httr::add_headers(`x-goog-api-key` = Sys.getenv("GEMINI_API_KEY")),
      httr::content_type_json(),
      body = jsonlite::toJSON(body, auto_unbox = TRUE),
      httr::timeout(300)
    )
    status <- httr::status_code(response)
    if (status == 200) {
      result <- jsonlite::fromJSON(
        httr::content(response, as = "text", encoding = "UTF-8"),
        simplifyVector = FALSE
      )
      parts <- result$candidates[[1]]$content$parts
      return(paste(vapply(parts, function(p) p$text, ""), collapse = ""))
    }
    message("  Gemini returned status ", status, ", attempt ", attempt)
    if (!status %in% c(429, 500, 503)) break
    Sys.sleep(60)
  }
  stop(
    "Gemini request failed: ",
    httr::content(response, as = "text", encoding = "UTF-8")
  )
}

#' Split lines into chunks of at most 'max_size' characters
split_in_chunks <- function(lines, max_size) {
  chunk_ids <- cumsum(nchar(lines) + 1) %/% max_size
  unname(split(lines, chunk_ids))
}

if (Sys.getenv("GEMINI_API_KEY") == "") {
  stop("Environment variable GEMINI_API_KEY is not set")
}

feedback <- read.csv(csv_filename, encoding = "UTF-8")
feedback <- feedback[
  !feedback$feedback %in% c("No feedback found", "Only inline feedback found"),
]
lines <- paste0(
  "[", feedback$course_name, ", ", feedback$course_date, ", ",
  feedback$feedback_type, "] ", feedback$feedback
)
chunks <- split_in_chunks(lines, max_chunk_size)
message(
  "Summarizing ", length(lines), " lines of feedback in ",
  length(chunks), " chunks, using ", gemini_model
)

chunk_summaries <- character(0)
for (i in seq_along(chunks)) {
  message("Summarizing chunk ", i, " of ", length(chunks))
  prompt <- paste(
    context,
    "Below is part of the feedback.",
    "For each teacher named in it, list what learners appreciated and",
    "what could be improved, with the course names and dates.",
    "Do the same for the feedback that names no teacher, under the heading",
    "'Courses in general'.",
    "Be concrete and keep it short.",
    "\n\nFeedback:\n\n",
    paste(chunks[[i]], collapse = "\n")
  )
  chunk_summaries[i] <- ask_gemini(prompt)
}

message("Merging the summaries")
prompt <- paste(
  context,
  "Below are summaries of parts of all the feedback.",
  "Merge these into one summary in Markdown.",
  "Start with a level 2 heading per teacher, with Richèl first,",
  "then a level 2 heading 'Courses in general'.",
  "Below each heading, write the sections",
  "'What learners appreciate' and 'What could be improved',",
  "as bulleted lists, with the most common points first.",
  "Mention how often a point was made, if known.",
  "Do not add a title, nor an introduction or conclusion.",
  "\n\nSummaries:\n\n",
  paste(chunk_summaries, collapse = "\n\n---\n\n")
)
summary <- ask_gemini(prompt)

lines <- c(
  "# Evaluation results summary",
  "",
  paste0(
    "Summary of the [feedback of learners](feedback.md) per teacher, ",
    "written by the LLM `", gemini_model, "` on ", Sys.Date(), " ",
    "by [`summarize_feedback.R`](summarize_feedback.R)."
  ),
  "Teachers are determined from the names in the feedback.",
  "As this is written by an LLM, it may contain mistakes.",
  "",
  trimws(summary)
)
writeLines(enc2utf8(lines), md_filename, useBytes = TRUE)
message("Wrote summary to ", md_filename)
