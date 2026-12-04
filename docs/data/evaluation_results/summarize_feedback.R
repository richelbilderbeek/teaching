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
#  1. Each comment is tied to one or more teachers, using teachers.csv
#     (the teachers per course day) and sessions.csv (the sessions per
#     course day and their teachers):
#     - a comment that names a teacher is tied to that teacher
#     - a comment on a course day with only one teacher is tied to that
#       teacher
#     - else, the LLM ties a comment to the teacher of the session it is
#       about, e.g. 'The Slurm part was too fast' to the teacher of the
#       session about Slurm
#     Comments that cannot be tied to a teacher are ignored
#  2. Per teacher, the number of comments per theme are counted in R,
#     see 'themes'
#  3. Per teacher, the LLM summarizes the comments tied to that teacher
#  4. The answers on the pace of the course are counted in R,
#     per year and per course
#
# Usage:
#
#   Rscript summarize_feedback.R [feedback.csv] [summary.md] \
#     [teachers.csv] [sessions.csv]

library(httr)
library(jsonlite)

# Feedback contains non-ASCII characters, e.g. 'ö', so use UTF-8
if (!l10n_info()$`UTF-8`) {
  for (utf8_locale in c("C.UTF-8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", utf8_locale)))) break
  }
}

gemini_model <- Sys.getenv("GEMINI_MODEL", unset = "gemini-3.5-flash-lite")

# Maximum number of characters of feedback per request
max_chunk_size <- 60000

# Seconds to wait between requests, to stay below the rate limit
seconds_between_requests <- 5

# Themes that are counted per teacher: a theme name with a
# regular expression (case-insensitive) that a comment must match
themes <- c(
  "Pace: too fast" = "too fast|bit fast|quick|rush|tight|hurr|intensive",
  "Pace: too slow" = "too slow|bit slow|boring",
  "Exercises" = "exerci|excerci|assignment",
  "Breakout rooms" = "breakout|break-out|break out room|\\brooms?\\b",
  "Group work, pair programming" =
    "pair.?programming|group ?work|\\bgroups?\\b",
  "Technical problems" = paste0(
    "technical|install|\\berrors?\\b|\\bbugs?\\b|crash|",
    "did ?n.?t work|not working|connection|\\bvpn\\b|thinlinc"
  ),
  "Course material" = "material|documentation|website|\\bnotes\\b|slides",
  "Clear explanations" = "\\bclear|explain|explanation",
  "Engaging teaching" = "enthusias|energ|engag|\\bfun\\b|humou?r|motivat"
)

# Categories of answers on the pace of a course, with a
# regular expression (case-insensitive) that an answer must match.
# The first matching rule is used
fast_regex <- paste0(
  "fast|quick|rush|tight|intens|hurr|high pace|too much|little time|",
  "less time|more time|not enough time|no time"
)
good_regex <- paste0(
  "good|\\bok|okay|fine|great|excellent|adequate|balanced|appropriate|",
  "perfect|\\bright\\b|nice|well|suitable"
)
pace_rules <- data.frame(
  category = c("Good", "Too slow", "Good, but a bit fast", "Too fast", "Good"),
  regex = c(
    "neither|not too (fast|slow)|not so (fast|slow)|just right|right pace",
    "slow|boring",
    paste0(
      "(", good_regex, ").*(", fast_regex, ")|(", fast_regex, ").*(",
      good_regex, ")"
    ),
    fast_regex,
    good_regex
  )
)

#' Ask Gemini a question. Retries if the rate limit is reached
#' @param prompt the question
#' @param json TRUE to get an answer in JSON
ask_gemini <- function(prompt, json = FALSE) {
  url <- paste0(
    "https://generativelanguage.googleapis.com/v1beta/models/",
    gemini_model, ":generateContent"
  )
  body <- list(contents = list(list(parts = list(list(text = prompt)))))
  if (json) {
    body$generationConfig <- list(responseMimeType = "application/json")
  }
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

#' Split texts into chunks of at most 'max_size' characters
split_in_chunks <- function(texts, max_size) {
  chunk_ids <- cumsum(nchar(texts) + 1) %/% max_size
  unname(split(texts, chunk_ids))
}

#' Write a count with its noun, e.g. '1 course day' or '2 course days'
pluralize <- function(n, noun) {
  paste(n, if (n == 1) noun else paste0(noun, "s"))
}

#' Does a text name a teacher, by first name or surname?
#' @param texts the texts
#' @param teacher the full name of the teacher, e.g. 'Björn Claremar'
names_teacher <- function(texts, teacher) {
  words <- strsplit(teacher, " ")[[1]]
  regex <- paste0("\\b(", paste(words, collapse = "|"), ")\\b")
  grepl(regex, texts, perl = TRUE)
}

#' Create an empty data frame of ties between comments and teachers
no_ties <- function() {
  data.frame(comment = integer(0), teacher = character(0), how = character(0))
}

#' Tie comments to the teachers of their course day,
#' using the names in the comments and the number of teachers of that day
#'
#' @param feedback the feedback, with a column 'day'
#' @param teachers the teachers per course day, with a column 'day'
#' @return a data frame with columns 'comment' (the row in 'feedback'),
#'   'teacher' and 'how' ('named' or 'only teacher')
tie_by_name <- function(feedback, teachers) {
  ties <- list(no_ties())
  for (teacher in unique(teachers$teacher)) {
    is_named <- which(names_teacher(feedback$feedback, teacher))
    ties[[length(ties) + 1]] <- data.frame(
      comment = is_named, teacher = rep(teacher, length(is_named)),
      how = rep("named", length(is_named))
    )
  }
  ties <- do.call(rbind, ties)
  n_teachers <- table(teachers$day)
  is_single <- which(
    !seq_len(nrow(feedback)) %in% ties$comment &
      feedback$day %in% names(n_teachers)[n_teachers == 1]
  )
  rbind(ties, data.frame(
    comment = is_single,
    teacher = teachers$teacher[match(feedback$day[is_single], teachers$day)],
    how = rep("only teacher", length(is_single))
  ))
}

#' Create the text of one course day, with its sessions and comments,
#' for the LLM to tie the comments to sessions
day_to_text <- function(day, feedback, comments, sessions) {
  s <- sessions[sessions$day == day, ]
  ids <- comments[feedback$day[comments] == day]
  paste0(
    "Course day: ", day, "\nSessions:\n",
    paste0("- ", s$session, " (", s$teacher, ")", collapse = "\n"),
    "\nComments:\n",
    paste0("[", ids, "] ", feedback$feedback[ids], collapse = "\n")
  )
}

#' Convert the JSON answer of the LLM to ties
#' @param answer the answer, e.g. '[{"id": 12, "teachers": ["Björn"]}]'
answer_to_ties <- function(answer, feedback, comments, sessions) {
  answer <- gsub("^```(json)?|```$", "", trimws(answer))
  items <- tryCatch(
    jsonlite::fromJSON(answer, simplifyVector = FALSE),
    error = function(e) list()
  )
  ties <- list(no_ties())
  for (item in items) {
    id <- suppressWarnings(as.integer(item$id))
    if (length(id) != 1 || !id %in% comments) next
    day_teachers <- sessions$teacher[sessions$day == feedback$day[id]]
    teachers <- intersect(unlist(item$teachers), day_teachers)
    if (length(teachers) == 0) next
    ties[[length(ties) + 1]] <- data.frame(
      comment = id, teacher = teachers, how = "session"
    )
  }
  do.call(rbind, ties)
}

#' Tie comments to teachers using the sessions of their course day,
#' using the LLM
#'
#' @param feedback the feedback, with a column 'day'
#' @param comments the rows in 'feedback' to tie
#' @param sessions the sessions per course day, with a column 'day'
#' @return a data frame with columns 'comment', 'teacher' and 'how'
tie_by_session <- function(feedback, comments, sessions) {
  comments <- comments[feedback$day[comments] %in% sessions$day]
  if (length(comments) == 0) {
    return(no_ties())
  }
  days <- unique(feedback$day[comments])
  blocks <- vapply(days, day_to_text, "", feedback, comments, sessions)
  chunks <- split_in_chunks(blocks, max_chunk_size)
  message(
    "Tying ", length(comments), " comments to sessions in ",
    pluralize(length(chunks), "request")
  )
  ties <- list(no_ties())
  for (chunk in chunks) {
    answer <- ask_gemini(paste(
      "Below are course days, each with its sessions (with the teacher",
      "in brackets) and comments of learners (with an ID in square",
      "brackets). For each comment that is clearly about one or more",
      "specific sessions, give the teachers of those sessions.",
      "Leave out comments that are about the course day in general,",
      "or that cannot be tied to a specific session.",
      "Answer in JSON, as a list of objects with the fields",
      "'id' (a number) and 'teachers' (a list of full names),",
      "e.g. [{\"id\": 12, \"teachers\": [\"Björn Claremar\"]}].",
      "\n\n", paste(chunk, collapse = "\n\n")
    ), json = TRUE)
    ties[[length(ties) + 1]] <- answer_to_ties(
      answer, feedback, comments, sessions
    )
  }
  do.call(rbind, ties)
}

#' Count the comments per theme
#' @return a Markdown table, or nothing if no theme is found
count_themes <- function(texts) {
  counts <- vapply(themes, function(regex) {
    sum(grepl(regex, texts, ignore.case = TRUE, perl = TRUE))
  }, 1)
  counts <- counts[counts > 0]
  if (length(counts) == 0) {
    return(character(0))
  }
  counts <- sort(counts, decreasing = TRUE)
  c(
    "### Themes",
    "",
    "Number of comments that mention a theme, found by keywords:",
    "",
    "Theme | Comments",
    "------|---------",
    paste(names(counts), "|", counts),
    ""
  )
}

#' Determine the category of answers on the pace of a course
categorize_pace <- function(answers) {
  vapply(answers, function(answer) {
    for (i in seq_len(nrow(pace_rules))) {
      if (grepl(pace_rules$regex[i], answer, ignore.case = TRUE, perl = TRUE)) {
        return(pace_rules$category[i])
      }
    }
    "Other"
  }, "", USE.NAMES = FALSE)
}

#' Create a Markdown table of the number of answers per pace category
#' @param groups the group of each answer, e.g. the year
#' @param categories the pace category of each answer
#' @param group_name the name of the groups, e.g. 'Year'
pace_table <- function(groups, categories, group_name) {
  levels <- c("Too fast", "Good, but a bit fast", "Good", "Too slow", "Other")
  counts <- table(
    factor(groups, levels = unique(groups)),
    factor(categories, levels = levels)
  )
  c(
    paste(group_name, "|", paste(levels, collapse = " | "), "| Total"),
    paste(rep("---", length(levels) + 2), collapse = "|"),
    vapply(seq_len(nrow(counts)), function(i) {
      paste(
        rownames(counts)[i], "|", paste(counts[i, ], collapse = " | "),
        "|", sum(counts[i, ])
      )
    }, ""),
    ""
  )
}

#' Create the section on the pace of the courses
pace_section <- function(feedback) {
  pace <- feedback[feedback$feedback_type == "pace", ]
  # Two course days may share one evaluation: count each answer once
  pace <- pace[!duplicated(pace[, c("url", "feedback")]), ]
  if (nrow(pace) == 0) {
    return(character(0))
  }
  pace <- pace[order(pace$course_date, decreasing = TRUE), ]
  categories <- categorize_pace(pace$feedback)
  c(
    "## Pace",
    "",
    "Answers on the pace of the course, sorted in categories by keywords.",
    "",
    "### Pace per year",
    "",
    pace_table(substr(pace$course_date, 1, 4), categories, "Year"),
    "### Pace per course",
    "",
    pace_table(pace$course_name, categories, "Course"),
    ""
  )
}

#' Get the instructions of the prompt to summarize, for one teacher
get_context <- function(teacher) {
  paste(
    paste0("You analyse course evaluations of the teacher ", teacher, "."),
    "Each line is the feedback of one learner on a course day, as",
    "'[course name, course date] feedback'.",
    "Every comment is about", paste0(teacher, ","),
    "either by name, or about a session", teacher, "taught,",
    "or about a course day", teacher, "taught alone.",
    "If a comment also mentions other teachers, only use what it says",
    "about", paste0(teacher, "."),
    "Learners may use first names only, e.g. 'Björn' for 'Björn Claremar'.",
    "Refer to teachers by name, not by 'he' or 'she'.",
    "Use the spelling 'Richèl' for Richèl Bilderbeek."
  )
}

output_format <- paste(
  "Write the summary in Markdown, with the level 3 headings",
  "'What learners appreciate' and 'What could be improved',",
  "each followed by a bulleted list using '-',",
  "with the most important points first.",
  "Each point is one plain sentence, without bold or italic text,",
  "followed by its sources: the course names and dates of the comments",
  "it is based on, in brackets, e.g.",
  "'(Bianca workshop, Intermediate, 2026-11-23; HPC Python Day 3,",
  "2026-11-18)'. List at most 4 sources per point.",
  "Do not mention how often a point was made.",
  "Leave out a section if there are no points for it.",
  "Write at most 8 points per section.",
  "Do not add a title, nor an introduction or conclusion."
)

#' Summarize the comments tied to one teacher
summarize_teacher <- function(teacher, lines) {
  context <- get_context(teacher)
  chunks <- split_in_chunks(lines, max_chunk_size)
  message(
    "Summarizing ", pluralize(length(lines), "comment"), " for ", teacher,
    " in ", pluralize(length(chunks), "chunk")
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
      "List what learners appreciated and what could be improved.",
      "For each point, list the course names and dates of its comments.",
      "Be concrete and keep it short.",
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

#' Make the Markdown of the LLM consistent: '-' bullets, no bold text,
#' no placeholders, no headings of empty sections.
#' Only headings, bullets and empty lines are kept
clean_summary <- function(summary) {
  lines <- strsplit(trimws(summary), "\n")[[1]]
  lines <- sub("^(\\s*)[*+] ", "\\1- ", lines)
  lines <- lines[grepl("^(#|\\s*- |\\s*$)", lines)]
  lines <- gsub("\\*\\*|__", "", lines)
  lines <- lines[!grepl("^\\s*- *\\(no points", lines, ignore.case = TRUE)]
  is_content <- nzchar(trimws(lines))
  keep <- vapply(seq_along(lines), function(i) {
    if (!grepl("^###", lines[i])) return(TRUE)
    next_lines <- lines[-seq_len(i)][is_content[-seq_len(i)]]
    length(next_lines) > 0 && !grepl("^#", next_lines[1])
  }, TRUE)
  lines[keep]
}

#' Read a CSV file with a column 'day', e.g. 'Bianca workshop, 2026-11-23'
read_days_csv <- function(filename) {
  if (!file.exists(filename)) {
    return(data.frame(day = character(0), teacher = character(0)))
  }
  table <- read.csv(filename, encoding = "UTF-8")
  table$day <- paste(table$course_name, table$course_date, sep = ", ")
  table
}

#' Create the section of one teacher
teacher_section <- function(teacher, ties, feedback) {
  teacher_ties <- ties[ties$teacher == teacher, ]
  comments <- sort(unique(teacher_ties$comment))
  how <- table(factor(
    teacher_ties$how[!duplicated(teacher_ties$comment)],
    levels = c("named", "only teacher", "session")
  ))
  lines <- paste0(
    "[", feedback$day[comments], "] ", feedback$feedback[comments]
  )
  c(
    paste0("## ", teacher),
    "",
    paste0(
      "Based on ", pluralize(length(comments), "comment"), " from ",
      pluralize(length(unique(feedback$day[comments])), "course day"),
      ": ", how[["named"]], " naming ", teacher, ", ",
      how[["only teacher"]], " on course days ", teacher,
      " taught alone and ", how[["session"]], " on sessions ", teacher,
      " taught."
    ),
    "",
    count_themes(feedback$feedback[comments]),
    clean_summary(summarize_teacher(teacher, lines)),
    ""
  )
}

main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  csv_filename <- if (length(args) >= 1) args[1] else "feedback.csv"
  folder <- dirname(csv_filename)
  md_filename <- if (length(args) >= 2) {
    args[2]
  } else {
    file.path(folder, "evaluation_results_summary.md")
  }
  teachers_filename <- if (length(args) >= 3) {
    args[3]
  } else {
    file.path(folder, "teachers.csv")
  }
  sessions_filename <- if (length(args) >= 4) {
    args[4]
  } else {
    file.path(folder, "sessions.csv")
  }
  if (Sys.getenv("GEMINI_API_KEY") == "") {
    stop("Environment variable GEMINI_API_KEY is not set")
  }

  feedback <- read_days_csv(csv_filename)
  is_placeholder <- feedback$feedback %in%
    c("No feedback found", "Only inline feedback found")
  feedback <- feedback[!is_placeholder, ]
  teachers <- read_days_csv(teachers_filename)
  teachers <- unique(teachers[, c("day", "teacher")])
  sessions <- read_days_csv(sessions_filename)
  missing_days <- setdiff(unique(feedback$day), teachers$day)
  if (length(missing_days) > 0) {
    warning(
      "Course days without teachers in ", teachers_filename, ": ",
      paste(missing_days, collapse = "; ")
    )
  }

  ties <- tie_by_name(feedback, teachers)
  untied <- setdiff(seq_len(nrow(feedback)), ties$comment)
  ties <- rbind(ties, tie_by_session(feedback, untied, sessions))
  n_tied <- length(unique(ties$comment))
  how <- table(ties$how)
  message(
    "Tied ", n_tied, " of ", nrow(feedback), " comments to teachers: ",
    paste(names(how), how, sep = ": ", collapse = ", ")
  )

  n_comments <- sort(table(ties$teacher), decreasing = TRUE)
  teacher_order <- unique(c("Richèl Bilderbeek", names(n_comments)))
  teacher_order <- teacher_order[teacher_order %in% names(n_comments)]
  message(
    "Summarizing feedback for ", pluralize(length(teacher_order), "teacher"),
    ", using ", gemini_model
  )
  sections <- unlist(lapply(teacher_order, teacher_section, ties, feedback))

  lines <- c(
    "# Evaluation results summary",
    "",
    paste0(
      "Summary of the [feedback of learners](feedback.md), ",
      "written by [`summarize_feedback.R`](summarize_feedback.R) ",
      "on ", Sys.Date(), ", using the LLM `", gemini_model, "`. ",
      "As this is written by an LLM, it may contain mistakes."
    ),
    "",
    paste0(
      "Each comment is tied to the teachers it is about: ",
      "the teachers it names, ",
      "the teacher of a course day with only one teacher ",
      "(see [`teachers.csv`](teachers.csv)), ",
      "or, as determined by the LLM, the teachers of the sessions it is ",
      "about (see [`sessions.csv`](sessions.csv)). ",
      n_tied, " of ", nrow(feedback), " comments could be tied to a ",
      "teacher, the other comments are ignored."
    ),
    "",
    pace_section(feedback),
    sections
  )
  writeLines(enc2utf8(lines), md_filename, useBytes = TRUE)
  message("Wrote summary to ", md_filename)
}

# Run only when called as a script, not when sourced
if (sys.nframe() == 0) {
  main()
}
