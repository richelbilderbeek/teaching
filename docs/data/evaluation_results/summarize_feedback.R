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
#  1. teachers.csv lists the teachers per course and date
#  2. Per teacher, the feedback of the courses they taught is summarized.
#     If this does not fit in one request, the feedback is split into
#     chunks that are summarized first, after which these summaries
#     are merged
#
# Usage:
#
#   Rscript summarize_feedback.R [feedback.csv] [summary.md] [teachers.csv]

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
teachers_filename <- if (length(args) >= 3) {
  args[3]
} else {
  file.path(dirname(csv_filename), "teachers.csv")
}

gemini_model <- Sys.getenv("GEMINI_MODEL", unset = "gemini-3.5-flash-lite")

# Maximum number of characters of feedback per request
max_chunk_size <- 60000

# Seconds to wait between requests, to stay below the rate limit
seconds_between_requests <- 5

#' Ask Gemini a question. Retries if the rate limit is reached
ask_gemini <- function(prompt) {
  url <- paste0(
    "https://generativelanguage.googleapis.com/v1beta/models/",
    gemini_model, ":generateContent"
  )
  body <- list(contents = list(list(parts = list(list(text = prompt)))))
  for (attempt in 1:5) {
    Sys.sleep(seconds_between_requests)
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

#' Remove placeholders, e.g. '* (No points mentioned)',
#' and the headings of sections that become empty
remove_empty_sections <- function(lines) {
  lines <- lines[!grepl("^\\s*[-*] *\\(no points", lines, ignore.case = TRUE)]
  is_content <- nzchar(trimws(lines))
  keep <- vapply(seq_along(lines), function(i) {
    if (!grepl("^###", lines[i])) return(TRUE)
    next_lines <- lines[-seq_len(i)][is_content[-seq_len(i)]]
    length(next_lines) > 0 && !grepl("^#", next_lines[1])
  }, TRUE)
  lines[keep]
}

#' Get the context of the prompts, for one teacher
get_context <- function(teacher) {
  paste(
    paste0("You analyse course evaluations of the teacher ", teacher, "."),
    "Each line is the feedback of one learner on a course day, as",
    "'[course name, course date, teachers of that day] feedback'.",
    "Summarize what this feedback says about", teacher, "and the",
    paste0("course days ", teacher, " taught:"),
    "feedback that names", teacher, "is about", paste0(teacher, ";"),
    "feedback that names another teacher is about that other teacher",
    "and must be ignored;",
    "feedback that names no teacher is about the course day as a whole,",
    "which", teacher, "taught together with the other teachers of that day.",
    "Learners may use first names only, e.g. 'Björn' for 'Björn Claremar'.",
    "Refer to teachers by name, not by 'he' or 'she'.",
    "Use the spelling 'Richèl' for Richèl Bilderbeek."
  )
}

output_format <- paste(
  "Write the summary in Markdown, with the level 3 headings",
  "'What learners appreciate' and 'What could be improved',",
  "each followed by a bulleted list, with the most common points first.",
  "Mention how often a point was made, if more than once.",
  "Leave out a section if there are no points for it.",
  "Be concrete and keep it short: at most 8 points per section.",
  "Do not add a title, nor an introduction or conclusion."
)

#' Summarize the feedback of one teacher
summarize_teacher <- function(teacher, lines) {
  context <- get_context(teacher)
  chunks <- split_in_chunks(lines, max_chunk_size)
  message(
    "Summarizing ", length(lines), " lines of feedback for ", teacher,
    " in ", length(chunks), " chunk(s)"
  )
  if (length(chunks) == 1) {
    return(ask_gemini(paste(
      context, output_format,
      "\n\nFeedback:\n\n", paste(chunks[[1]], collapse = "\n")
    )))
  }
  chunk_summaries <- vapply(chunks, function(chunk) {
    ask_gemini(paste(
      context,
      "Below is part of the feedback.",
      "List what learners appreciated and what could be improved,",
      "with how often each point was made. Be concrete and keep it short.",
      "\n\nFeedback:\n\n", paste(chunk, collapse = "\n")
    ))
  }, "")
  ask_gemini(paste(
    context,
    "Below are summaries of parts of the feedback. Merge these.",
    output_format,
    "\n\nSummaries:\n\n",
    paste(chunk_summaries, collapse = "\n\n---\n\n")
  ))
}

if (Sys.getenv("GEMINI_API_KEY") == "") {
  stop("Environment variable GEMINI_API_KEY is not set")
}

feedback <- read.csv(csv_filename, encoding = "UTF-8")
feedback <- feedback[
  !feedback$feedback %in% c("No feedback found", "Only inline feedback found"),
]
teachers <- read.csv(teachers_filename, encoding = "UTF-8")

# Teachers of each course day, e.g. 'Richèl Bilderbeek, Björn Claremar'
course_days <- paste(teachers$course_name, teachers$course_date)
teachers_per_day <- tapply(
  teachers$teacher, course_days, paste, collapse = ", "
)
feedback_days <- paste(feedback$course_name, feedback$course_date)
missing_days <- unique(feedback_days[!feedback_days %in% course_days])
if (length(missing_days) > 0) {
  warning(
    "Course days without teachers in ", teachers_filename, ": ",
    paste(missing_days, collapse = "; ")
  )
}
lines <- paste0(
  "[", feedback$course_name, ", ", feedback$course_date, ", ",
  teachers_per_day[feedback_days], "] ", feedback$feedback
)

# Teachers, sorted by the amount of feedback, with Richèl first
n_lines <- vapply(unique(teachers$teacher), function(teacher) {
  sum(feedback_days %in% course_days[teachers$teacher == teacher])
}, 1)
n_lines <- n_lines[n_lines > 0]
teacher_order <- names(sort(n_lines, decreasing = TRUE))
teacher_order <- unique(c("Richèl Bilderbeek", teacher_order))
teacher_order <- teacher_order[teacher_order %in% names(n_lines)]
message(
  "Summarizing feedback for ", length(teacher_order), " teachers, using ",
  gemini_model
)

sections <- character(0)
for (teacher in teacher_order) {
  is_taught <- feedback_days %in% course_days[teachers$teacher == teacher]
  summary <- summarize_teacher(teacher, lines[is_taught])
  summary <- remove_empty_sections(strsplit(trimws(summary), "\n")[[1]])
  sections <- c(
    sections,
    paste0("## ", teacher),
    "",
    paste0(
      "Based on ", sum(is_taught), " pieces of feedback from ",
      length(unique(feedback_days[is_taught])), " course days."
    ),
    "",
    summary,
    ""
  )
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
    "The teachers per course day are in [`teachers.csv`](teachers.csv). ",
    "Feedback that names no teacher counts for all teachers of that day."
  ),
  "As this is written by an LLM, it may contain mistakes.",
  "",
  sections
)
writeLines(enc2utf8(lines), md_filename, useBytes = TRUE)
message("Wrote summary to ", md_filename)
