#!/usr/bin/env Rscript
#
# Conclude the teacher team of a course day, by reading the schedule
# of the course's git repository, as it was on the course date.
#
# The teacher team differs in time. Hence, the schedule is read from the
# last commit on or before the course date. This gives the same schedule
# as 'git checkout'-ing the repository to that date, without changing
# the working copy of the repository.
#
# The schedule is a Markdown table with a column named 'Who', 'Teacher'
# or 'Teacher(s)', or a TSV file with an 'attendees' column.
# Abbreviations, e.g. 'R', are expanded using a legend in the schedule,
# e.g. '`R`: Richèl', and then using 'full_names'.
# If the schedule has a 'Day' column, only the teachers of the course day
# are used: 'day N' in the course name selects the N-th day,
# else the weekday of the course date is used.
#
# Usage:
#
#   Rscript conclude_teachers.R [--sessions] repo_folder date \
#     [course_name] [schedule]
#
#  - --sessions: show the sessions and their teachers, as CSV,
#    instead of only the teachers
#  - repo_folder: path to a clone of the course's repository, with history
#  - date: the course date, e.g. 2026-11-23
#  - course_name: optional, e.g. 'Programming Formalisms, day 2'
#  - schedule: optional, path of the schedule in the repository,
#    e.g. 'docs/beginner/schedule.md'. If omitted, all files called
#    'schedule.md' or 'schedule.tsv' are used, else 'README.md',
#    'docs/index.md' and 'docs-mk/index.md'
#
# Example:
#
#   Rscript conclude_teachers.R ~/GitHubs/bianca_workshops 2026-11-23 \
#     "Bianca workshop, Intermediate" docs/intermediate/schedule.md
#
# Output: the teachers, one per line, or with '--sessions' a CSV with
# columns 'teacher' and 'session'. A session taught by two teachers has a
# row per teacher

# Feedback contains non-ASCII characters, e.g. 'ö', so use UTF-8
if (!l10n_info()$`UTF-8`) {
  for (utf8_locale in c("C.UTF-8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", utf8_locale)))) break
  }
}
invisible(Sys.setlocale("LC_TIME", "C"))

# Abbreviations and first names, with the full names of the teachers
full_names <- c(
  "R" = "Richèl Bilderbeek", "RB" = "Richèl Bilderbeek",
  "Richèl" = "Richèl Bilderbeek", "Richel" = "Richèl Bilderbeek",
  "Richel Bilderbeek" = "Richèl Bilderbeek",
  "B" = "Björn Claremar", "BC" = "Björn Claremar", "Björn" = "Björn Claremar",
  "Bj" = "Björn Claremar",
  "P" = "Pavlin Mitev", "Pavlin" = "Pavlin Mitev",
  "L" = "Lars Eklund", "LE" = "Lars Eklund", "Lars" = "Lars Eklund",
  "J" = "Jayant Yadav", "Jayant" = "Jayant Yadav",
  "M" = "Marcus Lundberg", "ML" = "Marcus Lundberg",
  "Marcus" = "Marcus Lundberg",
  "D" = "Diana Iusan", "Diana" = "Diana Iusan",
  "Birgitte" = "Birgitte Brydsö",
  "Pedro" = "Pedro Ojeda", "Rebecca" = "Rebecca Pitts",
  "JN" = "Jon Ander Novella",
  "Meike" = "Meike Latz", "Martin" = "Martin Jonsson",
  "Lonni" = "Lonni Bresancon",
  "Anders Hast (InfraVis)" = "Anders Hast"
)

# Values in a teacher column that are not teachers
not_teachers <- c(
  "", ".", "-", "?", "All", "all", "TBD", "In parallel", "Several", "BR"
)

#' Run git in a repository and return its output
run_git <- function(repo_folder, ...) {
  args <- shQuote(c("-C", path.expand(repo_folder), ...))
  suppressWarnings(system2("git", args, stdout = TRUE, stderr = FALSE))
}

#' Split cells with teachers, e.g. 'R, P' or 'BC + JN (LE, RB)',
#' into teachers. Teachers in brackets are helpers and are left out
split_teachers <- function(cells) {
  cells <- sub("\\(.*$", "", gsub("\\)", "", cells))
  teachers <- unlist(strsplit(cells, ",|/|&| and |\\+"))
  teachers <- trimws(gsub("\\s+", " ", gsub("[*`]", "", teachers)))
  teachers[!teachers %in% not_teachers]
}

#' Read the legend of a schedule, e.g. '`B`: Björn, `R`: Richèl'
#' @return a named vector, with the abbreviations as names
read_legend <- function(text) {
  name_regex <- "[A-ZÀ-Ý][[:alpha:]èéöäåü]+( [A-ZÀ-Ý][[:alpha:]èéöäåü-]+)?"
  regex <- paste0("`?\\b([A-Z]{1,2})`?\\s*[:=]\\s*(", name_regex, ")")
  matches <- regmatches(text, gregexpr(regex, text, perl = TRUE))[[1]]
  legend <- trimws(sub(".*[:=]\\s*", "", matches))
  names(legend) <- sub("`?\\b([A-Z]{1,2})`?\\s*[:=].*", "\\1", matches,
    perl = TRUE
  )
  legend
}

#' Split a row of a Markdown table into its cells
split_row <- function(line) {
  trimws(strsplit(sub("^\\|", "", line), "\\|")[[1]])
}

#' Read the teacher and day columns of one Markdown table
#' @param lines the rows of the table, without the header and separator
#' @param col index of the teacher column
#' @param day_col index of the day column, NA if absent
#' @param heading_day the day from the heading above the table,
#'   e.g. 'Day 3', used if there is no day column
#' @param topic_col index of the topic column, NA if absent
#' @return a data frame with columns 'teacher', 'day' and 'session'
read_table <- function(lines, col, day_col, heading_day = "", topic_col = NA) {
  rows <- lapply(lines, split_row)
  rows <- rows[vapply(rows, length, 1) >= col]
  day_cells <- if (is.na(day_col)) {
    rep(heading_day, length(rows))
  } else {
    vapply(rows, function(row) {
      if (length(row) >= day_col) row[day_col] else ""
    }, "")
  }
  # A day of '.' or empty means: the same day as the row above
  days <- Reduce(function(previous, cell) {
    if (cell %in% c(".", "")) previous else cell
  }, day_cells, accumulate = TRUE, "")[-1]
  sessions <- if (is.na(topic_col)) {
    rep("", length(rows))
  } else {
    vapply(rows, function(row) {
      if (length(row) >= topic_col) row[topic_col] else ""
    }, "")
  }
  data.frame(
    teacher = vapply(rows, `[`, "", col), day = days,
    session = clean_session(sessions)
  )
}

#' Clean the title of a session, e.g. '[Login](login.md)' becomes 'Login'
clean_session <- function(text) {
  text <- gsub("\\[([^]]*)\\]\\([^)]*\\)", "\\1", text)
  text <- gsub("<!--.*?-->", "", text, perl = TRUE)
  text <- gsub(":[a-z_]+:|[*`]", "", text)
  trimws(gsub("\\s+", " ", text))
}

#' Read the cells of the teacher, day and topic columns of the Markdown
#' tables in a schedule
#' @return a data frame with columns 'teacher', 'day' and 'session'
read_schedule_tables <- function(text) {
  lines <- strsplit(text, "\n")[[1]]
  teacher_regex <- "^(who|teachers?|teacher\\(s\\)|lecturer)$"
  topic_regex <- "^(what|topic|subject|description|title|session|content)$"
  is_table_row <- grepl("\\|", lines)
  tables <- list(data.frame(
    teacher = character(0), day = character(0), session = character(0)
  ))
  heading_day <- ""
  day_regex <- paste0(
    "\\b(day [0-9]+|monday|tuesday|wednesday|thursday|friday|",
    "saturday|sunday)\\b"
  )
  i <- 1
  while (i <= length(lines)) {
    # A heading, e.g. '## Day 3: Development', sets the day of the tables below
    if (grepl("^#", lines[i])) {
      m <- regmatches(
        lines[i], regexpr(day_regex, lines[i], ignore.case = TRUE)
      )
      heading_day <- if (length(m) > 0) m else ""
    }
    header <- split_row(lines[i])
    col <- grep(teacher_regex, header, ignore.case = TRUE)[1]
    if (!is_table_row[i] || is.na(col)) {
      i <- i + 1
      next
    }
    first <- i + 2
    last <- first
    while (last <= length(lines) && is_table_row[last]) last <- last + 1
    if (last > first) {
      day_col <- grep("^day$", header, ignore.case = TRUE)[1]
      topic_col <- grep(topic_regex, header, ignore.case = TRUE)[1]
      tables[[length(tables) + 1]] <- read_table(
        lines[first:(last - 1)], col, day_col, heading_day, topic_col
      )
    }
    i <- last
  }
  do.call(rbind, tables)
}

#' Select the rows of the course day from a schedule.
#' 'day N' in the course name selects the N-th day,
#' else the weekday of the course date is used
select_course_day <- function(schedule, date, course_name) {
  unique_days <- unique(schedule$day[nzchar(schedule$day)])
  if (length(unique_days) <= 1 || grepl("whole course", course_name)) {
    return(schedule)
  }
  day_number <- suppressWarnings(
    as.integer(sub(".*day ([0-9]).*", "\\1", course_name, ignore.case = TRUE))
  )
  if (!is.na(day_number)) {
    # Prefer a day called 'Day N', else use the N-th day
    is_day_n <- grepl(paste0("\\bday ", day_number, "\\b"), schedule$day,
      ignore.case = TRUE
    )
    if (any(is_day_n)) {
      return(schedule[is_day_n, ])
    }
    if (day_number <= length(unique_days)) {
      return(schedule[schedule$day == unique_days[day_number], ])
    }
  }
  weekday <- format(as.Date(date), "%A")
  if (any(grepl(weekday, unique_days, ignore.case = TRUE))) {
    return(schedule[grepl(weekday, schedule$day, ignore.case = TRUE), ])
  }
  schedule
}

#' Expand abbreviations and first names of teachers to full names
#' @param teachers the teachers, e.g. 'R' or 'Björn'
#' @param legend the legend of the schedule, see 'read_legend'
expand_names <- function(teachers, legend = character(0)) {
  teachers <- ifelse(teachers %in% names(legend), legend[teachers], teachers)
  ifelse(teachers %in% names(full_names), full_names[teachers], teachers)
}

#' Conclude the sessions and their teachers from the text of a schedule
#' @param text the text of the schedule
#' @param date the course date, e.g. '2026-11-23'
#' @param course_name the course name, e.g. 'Programming Formalisms, day 2'
#' @return a data frame with columns 'teacher' and 'session',
#'   with one row per teacher per session
parse_schedule_sessions <- function(text, date, course_name = "") {
  if (grepl("^start\tend\ttitle\tattendees", text)) {
    schedule <- read.delim(text = text, quote = "")
    schedule <- schedule[substr(schedule$start, 1, 10) == date, ]
    schedule <- data.frame(
      teacher = schedule$attendees, session = clean_session(schedule$title)
    )
    legend <- character(0)
  } else {
    schedule <- select_course_day(
      read_schedule_tables(text), date, course_name
    )
    legend <- read_legend(text)
  }
  rows <- lapply(seq_len(nrow(schedule)), function(i) {
    teachers <- expand_names(split_teachers(schedule$teacher[i]), legend)
    teachers <- teachers[!teachers %in% not_teachers]
    data.frame(
      teacher = teachers, session = rep(schedule$session[i], length(teachers))
    )
  })
  empty <- data.frame(teacher = character(0), session = character(0))
  sessions <- do.call(rbind, c(list(empty), rows))
  unique(sessions)
}

#' Conclude the teachers from the text of a schedule
#' @param text the text of the schedule
#' @param date the course date, e.g. '2026-11-23'
#' @param course_name the course name, e.g. 'Programming Formalisms, day 2'
parse_schedule <- function(text, date, course_name = "") {
  unique(parse_schedule_sessions(text, date, course_name)$teacher)
}

#' Conclude the sessions and their teachers of a course day from the
#' schedule in the course's repository, as it was on the course date
#'
#' @param repo_folder path to a clone of the course's repository
#' @param date the course date, e.g. '2026-11-23'
#' @param course_name the course name, e.g. 'Programming Formalisms, day 2'
#' @param schedule path of the schedule in the repository, NA to search
#' @return a data frame with columns 'teacher' and 'session'
conclude_sessions <- function(repo_folder, date, course_name = "",
                              schedule = NA) {
  sessions <- data.frame(teacher = character(0), session = character(0))
  commit <- run_git(
    repo_folder, "rev-list", "-1", paste0("--before=", date, " 23:59"), "HEAD"
  )
  if (length(commit) == 0) {
    return(sessions)
  }
  files <- run_git(repo_folder, "ls-tree", "-r", "--name-only", commit)
  if (!is.na(schedule)) {
    files <- files[files == schedule]
  } else {
    schedule_files <- files[grepl("(^|/)schedule\\.(md|tsv)$", files)]
    files <- if (length(schedule_files) > 0) {
      schedule_files
    } else {
      files[files %in% c("README.md", "docs/index.md", "docs-mk/index.md")]
    }
  }
  for (file in files) {
    text <- paste(run_git(repo_folder, "show", paste0(commit, ":", file)),
      collapse = "\n"
    )
    sessions <- rbind(
      sessions, parse_schedule_sessions(text, date, course_name)
    )
  }
  unique(sessions)
}

#' Conclude the teachers of a course day from the schedule
#' in the course's repository, as it was on the course date
#'
#' @inheritParams conclude_sessions
#' @return the teachers, an empty vector if none are found
conclude_teachers <- function(repo_folder, date, course_name = "",
                              schedule = NA) {
  unique(conclude_sessions(repo_folder, date, course_name, schedule)$teacher)
}

main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  show_sessions <- "--sessions" %in% args
  args <- args[args != "--sessions"]
  if (length(args) < 2) {
    stop(
      "Usage: Rscript conclude_teachers.R repo_folder date ",
      "[course_name] [schedule]"
    )
  }
  sessions <- conclude_sessions(
    repo_folder = args[1],
    date = args[2],
    course_name = if (length(args) >= 3) args[3] else "",
    schedule = if (length(args) >= 4) args[4] else NA
  )
  if (show_sessions) {
    write.csv(sessions, stdout(), row.names = FALSE)
  } else {
    writeLines(enc2utf8(unique(sessions$teacher)), useBytes = TRUE)
  }
}

# Run only when called as a script, not when sourced
if (sys.nframe() == 0) {
  main()
}
