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
#  1. Only the feedback that mentions a teacher by name is used,
#     see 'teacher_names'
#  2. The feedback is split into chunks, each chunk is summarized per teacher
#  3. These summaries are merged into one summary per teacher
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

# Names of teachers, as first names and surnames.
# Only feedback that mentions one of these names is summarized
teacher_names <- c(
  "Richèl", "Bilderbeek",
  "Birgitte",
  "Björn",
  "Jayant",
  "Lars",
  "Lonni", "Bresancon",
  "Martin", "Jonsson",
  "Meike", "Latz",
  "Pavlin",
  "Pedro",
  "Sahar",
  "Stefan"
)

#' Does a text mention a teacher by name?
mentions_teacher <- function(texts) {
  regex <- paste0("\\b(", paste(teacher_names, collapse = "|"), ")\\b")
  grepl(regex, texts, perl = TRUE)
}

# Maximum number of characters of feedback per request
max_chunk_size <- 60000

context <- paste(
  "You analyse course evaluations of the teacher Richèl Bilderbeek.",
  "Richèl taught all these courses, sometimes together with other teachers.",
  "Each line is the feedback of one learner that mentions",
  "one or more teachers by name, as",
  "'[course name, course date, feedback type] feedback'.",
  "Only summarize what the feedback says about the named teachers.",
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
n_feedback <- nrow(feedback)
feedback <- feedback[mentions_teacher(feedback$feedback), ]
message(
  "Using ", nrow(feedback), " of ", n_feedback,
  " lines of feedback that mention a teacher by name"
)
lines <- paste0(
  "[", feedback$course_name, ", ", feedback$course_date, ", ",
  feedback$feedback_type, "] ", feedback$feedback
)
chunks <- split_in_chunks(lines, max_chunk_size)
message(
  "Summarizing ", length(lines), " lines of feedback in ",
  length(chunks), " chunks, using ", gemini_model
)

# The teachers mentioned, e.g. 'Richèl, Björn', to make sure
# each gets a section
mentioned_names <- teacher_names[vapply(teacher_names, function(name) {
  any(grepl(paste0("\\b", name, "\\b"), feedback$feedback, perl = TRUE))
}, TRUE)]
message("Teachers mentioned: ", paste(mentioned_names, collapse = ", "))

output_format <- paste(
  "Write one summary in Markdown.",
  "Write a level 2 heading for each of these teachers:",
  paste(mentioned_names, collapse = ", "),
  "(some of these are the surnames of the same teacher,",
  "use one heading per teacher, using the full name if known).",
  "Put Richèl first, then the other teachers",
  "sorted by how often they are mentioned.",
  "Do not skip any teacher, even if mentioned only once.",
  "Below each heading, write the sections",
  "'What learners appreciate' and 'What could be improved',",
  "as bulleted lists, with the most common points first.",
  "Leave out a section if there are no points for it.",
  "Mention how often a point was made, if more than once.",
  "Do not add a title, nor an introduction or conclusion."
)

if (length(chunks) == 1) {
  message("Summarizing the feedback")
  summary <- ask_gemini(paste(
    context, output_format,
    "\n\nFeedback:\n\n", paste(chunks[[1]], collapse = "\n")
  ))
} else {
  chunk_summaries <- character(0)
  for (i in seq_along(chunks)) {
    message("Summarizing chunk ", i, " of ", length(chunks))
    chunk_summaries[i] <- ask_gemini(paste(
      context,
      "Below is part of the feedback.",
      "For each teacher named in it, list what learners appreciated and",
      "what could be improved, with how often each point was made.",
      "Do not skip any teacher. Be concrete and keep it short.",
      "\n\nFeedback:\n\n",
      paste(chunks[[i]], collapse = "\n")
    ))
  }
  message("Merging the summaries")
  summary <- ask_gemini(paste(
    context,
    "Below are summaries of parts of all the feedback.",
    "Merge these.", output_format,
    "\n\nSummaries:\n\n",
    paste(chunk_summaries, collapse = "\n\n---\n\n")
  ))
}

lines <- c(
  "# Evaluation results summary",
  "",
  paste0(
    "Summary of the [feedback of learners](feedback.md) per teacher, ",
    "written by the LLM `", gemini_model, "` on ", Sys.Date(), " ",
    "by [`summarize_feedback.R`](summarize_feedback.R)."
  ),
  paste0(
    "Only the ", nrow(feedback), " pieces of feedback ",
    "that mention a teacher by name are used."
  ),
  "As this is written by an LLM, it may contain mistakes.",
  "",
  trimws(summary)
)
writeLines(enc2utf8(lines), md_filename, useBytes = TRUE)
message("Wrote summary to ", md_filename)
