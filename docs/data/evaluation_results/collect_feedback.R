#!/usr/bin/env Rscript
#
# Collect learner feedback from all evaluation pages linked to from
# https://github.com/richelbilderbeek/teaching/blob/main/docs/
# teaching_overview.md
#
# Output: a CSV file with columns
#
#  - course_name
#  - course_date
#  - url: where the feedback is found, e.g. a .txt file
#    or a section of an evaluation page
#  - feedback_type: 'pace' or 'any feedback'
#  - feedback: the feedback of one learner,
#    'Only inline feedback found' or 'No feedback found'
#
# For each evaluation page:
#
#  1. Get the page:
#     - try the live web page first
#     - if that fails for hpc.pages.naiss.se, use the Markdown source in
#       the local clone of the GitLab repository in ~/GitLabs/[repo_name]
#       (set the environment variable GITLABS_FOLDER to use another folder).
#       Set the environment variable USE_LOCAL_GITLABS to 'true' to
#       always use the local clones for hpc.pages.naiss.se
#     - if that fails for [owner].github.io or github.com,
#       use the Markdown source on GitHub
#  2. If the page links to .txt files with feedback,
#     use those: one learner per non-empty line.
#     If a filename contains 'pace', it is pace feedback
#  3. Else, use the bulleted lists below headings: one learner per bullet.
#     If a heading contains 'pace' or 'tempo', it is pace feedback
#  4. Else, if there is text below headings,
#     create one 'Only inline feedback found' row
#  5. Else, create one 'No feedback found' row
#
# Courses without an evaluation get one 'No feedback found' row.
# Courses in 'ignored_courses_regex' are left out.
# Misspelled names in the feedback are corrected, see 'name_corrections'
#
# Usage:
#
#   Rscript collect_feedback.R [output.csv]

library(httr)
library(xml2)

# Feedback contains non-ASCII characters, e.g. 'ö', so use UTF-8
if (!l10n_info()$`UTF-8`) {
  for (utf8_locale in c("C.UTF-8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", utf8_locale)))) break
  }
}

overview_url <- paste0(
  "https://raw.githubusercontent.com/richelbilderbeek/teaching/",
  "main/docs/teaching_overview.md"
)
gitlabs_folder <- Sys.getenv("GITLABS_FOLDER", unset = "~/GitLabs")
use_local_gitlabs <- tolower(Sys.getenv("USE_LOCAL_GITLABS")) == "true"
no_feedback_text <- "No feedback found"

# Courses to ignore: a regular expression on the course name
ignored_courses_regex <- "^(Lördagskurserna|tresinformal)$"
inline_feedback_text <- "Only inline feedback found"

# Corrections of misspelled names: a regular expression (Perl syntax)
# with the correct spelling. A trailing 's' (e.g. 'Richels') is kept
name_corrections <- c(
  # A name with its pronunciation, e.g. "Richel 'Rea-shell'", becomes "Richèl"
  "\\bRi(?:ch|cg)(?:ae|e|é|è)ll? '(?i:(?:rea|ri|re)-?(?:shell|kjell))'" =
    "Richèl",
  # Pronunciations, e.g. 'Rea-shell' or 'Ri-kjell'
  "(?i)\\b(?:rea|ri|re)-(?:shell|kjell)(?=s?\\b)" = "Richèl",
  "\\b[Rr]i(?:ch|cg)(?:ae|e|é|è|<U\\+00E[89]>)ll?(?=s?\\b)" = "Richèl",
  "\\bBjorn(?=s?\\b)" = "Björn",
  "\\bMaike(?=s?\\b)" = "Meike",
  "\\bJonnson(?=s?\\b)" = "Jonsson"
)

#' Correct the misspelled names in texts
correct_names <- function(texts) {
  for (regex in names(name_corrections)) {
    texts <- gsub(regex, name_corrections[[regex]], texts, perl = TRUE)
  }
  texts
}

# Names of HPC clusters. A line with only these names is not feedback,
# e.g. an answer to 'Which cluster did you use?'
hpc_cluster_names <- c(
  "alvis", "arrhenius", "berzelius", "bianca", "cosmos", "dardel",
  "kebnekaise", "leonardo", "lumi", "maja", "miarka", "pelle", "rackham",
  "sigma", "snowy", "tetralith", "vera"
)

#' Is a line ignored, as it is not the feedback of a learner?
#'
#' These are ignored:
#'  - statistics, e.g.
#'    'Mean: 4.5 | Standard Deviation: 0.7 | Coefficient of Variation: 14.5%'
#'    or 'Min: 2.0 | Lower Quartile: 4.0 | Median: 4.5 | ...'
#'  - only names of HPC clusters, e.g. 'Pelle' or 'Arrhenius'
#'  - only a number or a dash, e.g. '0.733333333333333' or '-'
#'  - number of answers, e.g. '5 answers' or '1 response'
#'  - counts of survey answers, e.g. 'Agree completely 2', 'Adequate 3'
#'    or 'Too slow 0'
#'  - numbered section titles of reports, e.g. '7.4. Average Number'
is_ignored_line <- function(text) {
  is_mean_statistics <- grepl("\\bMean:", text) &
    grepl("\\bStandard Deviation:", text)
  is_median_statistics <- grepl("\\bMedian:", text) &
    grepl("\\bQuartile:", text)
  is_statistics <- is_mean_statistics | is_median_statistics
  is_number <- grepl("^[-0-9.,/ %+]*$", text)
  is_n_answers <- grepl(
    "^[0-9]+ (answers?|responses?)$", text, ignore.case = TRUE
  )
  likert_regex <- paste0(
    "^(strongly |completely )?",
    "(agree|disagree|neutral|adequate|inadequate|no strong feelings|",
    "too fast|too slow|just right|about right)",
    "( completely| strongly)? [0-9]+$"
  )
  is_survey_count <- grepl(likert_regex, text, ignore.case = TRUE)
  is_section_title <- grepl("^[0-9]+(\\.[0-9]+)+\\.? ", text)
  words <- strsplit(tolower(text), "[^[:alnum:]]+")
  is_cluster_names <- vapply(words, function(w) {
    w <- w[w != "" & !w %in% c("and", "or")]
    length(w) > 0 && all(w %in% hpc_cluster_names)
  }, TRUE)
  is_statistics | is_cluster_names | is_number | is_n_answers |
    is_survey_count | is_section_title
}

# .txt files that are not the feedback of learners
non_feedback_txt_filenames <- c(
  "stats.txt", "success_score.txt", "observation.txt", "email.txt",
  "meeting_saved_new_chat.txt"
)

args <- commandArgs(trailingOnly = TRUE)
output_filename <- if (length(args) >= 1) args[1] else "feedback.csv"

#' Download a URL as text. Returns NULL if that fails
get_url_text <- function(url) {
  response <- tryCatch(
    httr::GET(url, httr::timeout(20)),
    error = function(e) NULL
  )
  if (is.null(response) || httr::status_code(response) != 200) {
    return(NULL)
  }
  httr::content(response, as = "text", encoding = "UTF-8")
}

#' Read a URL or a local file as text. Returns NULL if that fails
get_text <- function(location) {
  if (grepl("^https?://", location)) {
    return(get_url_text(location))
  }
  if (!file.exists(location) || dir.exists(location)) {
    return(NULL)
  }
  paste(readLines(location, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
}

#' Resolve a relative link, from a base URL or a local folder
resolve_link <- function(link, base) {
  if (grepl("^https?://", link)) {
    return(link)
  }
  if (grepl("^https?://", base)) {
    return(xml2::url_absolute(link, base))
  }
  normalizePath(file.path(base, link), mustWork = FALSE)
}

#' Convert '[text](url)' to 'text'
strip_md_links <- function(text) {
  trimws(gsub("\\[([^]]*)\\]\\([^)]*\\)", "\\1", text))
}

#' Convert a heading to the anchor that MkDocs and Zensical create
heading_to_anchor <- function(heading) {
  anchor <- tolower(strip_md_links(heading))
  anchor <- gsub("[^a-z0-9 _-]", "", anchor)
  gsub(" +", "-", trimws(anchor))
}

#' Ensure a URL ends with a slash
with_slash <- function(url) {
  if (grepl("/$", url)) url else paste0(url, "/")
}

#' Read the teaching overview table: one row per course and date.
#' The URL of the evaluation is NA if there is none
read_overview <- function(url) {
  lines <- strsplit(get_url_text(url), "\n")[[1]]
  # Table rows start with a date
  rows <- grep("^[0-9]{4}-[0-9]{2}-[0-9]{2} *\\|", lines, value = TRUE)
  cells <- strsplit(rows, "\\|")
  evaluation_cells <- vapply(cells, `[`, "", 5)
  # Links are either '](url)' or '](<url>)'
  link_regex <- "\\]\\((<[^>]+>|[^)]+)\\)"
  has_link <- grepl(link_regex, evaluation_cells)
  urls <- sub(paste0(".*?", link_regex, ".*"), "\\1", evaluation_cells)
  urls <- gsub("^<|>$", "", urls)
  data.frame(
    course_name = strip_md_links(vapply(cells, `[`, "", 3)),
    course_date = trimws(vapply(cells, `[`, "", 1)),
    url = ifelse(has_link, urls, NA_character_)
  )
}

#' Find the local clone of the GitLab repository of a hpc.pages.naiss.se site
#'
#' A repository is found if its MkDocs or Zensical configuration file
#' mentions the site, else if its folder has the same name as the site
find_local_naiss_repo <- function(site_name) {
  repos <- list.dirs(path.expand(gitlabs_folder), recursive = FALSE)
  for (repo in repos) {
    config_filenames <- file.path(repo, c("mkdocs.yml", "zensical.toml"))
    for (config_filename in config_filenames[file.exists(config_filenames)]) {
      config_text <- paste(
        readLines(config_filename, warn = FALSE),
        collapse = "\n"
      )
      site_url <- paste0("hpc.pages.naiss.se/training/", site_name)
      if (grepl(site_url, config_text, fixed = TRUE)) {
        return(repo)
      }
    }
  }
  repos <- repos[basename(repos) == site_name]
  if (length(repos) > 0) repos[1] else NULL
}

#' Get the possible locations of the Markdown source of a page
#'
#' @param root the root of the website source, e.g. a local folder or a
#'   URL on raw.githubusercontent.com
#' @param path the path of the page relative to the website root
get_md_candidates <- function(roots, path) {
  path <- sub("/$", "", path)
  c(
    outer(roots, paste0(path, "/", c("README.md", "index.md")), file.path),
    file.path(roots, paste0(path, ".md"))
  )
}

#' Get the possible locations of the Markdown source of an evaluation page
get_md_source_candidates <- function(url) {
  # https://hpc.pages.naiss.se/training/[site_name]/[path]
  m <- regmatches(url, regexec(
    "^https://hpc\\.pages\\.naiss\\.se/training/([^/]+)/(.*)$", url
  ))[[1]]
  if (length(m) > 0) {
    repo <- find_local_naiss_repo(m[2])
    if (is.null(repo)) {
      message("  no local clone found for '", m[2], "' in ", gitlabs_folder)
      return(character(0))
    }
    return(get_md_candidates(file.path(repo, c("doc", "docs", "")), m[3]))
  }
  # https://github.com/[owner]/[repo]/(blob|tree)/[branch]/[path]
  m <- regmatches(url, regexec(
    "^https://github\\.com/([^/]+)/([^/]+)/(blob|tree)/([^/]+)/(.*)$", url
  ))[[1]]
  if (length(m) > 0) {
    raw_url <- paste0(
      "https://raw.githubusercontent.com/",
      m[2], "/", m[3], "/", m[5], "/", m[6]
    )
    if (grepl("\\.md$", raw_url)) {
      return(raw_url)
    }
    return(paste0(sub("/$", "", raw_url), c("/README.md", "/index.md")))
  }
  # https://[owner].github.io/[repo]/[path]
  m <- regmatches(url, regexec(
    "^https://([^.]+)\\.github\\.io/([^/]+)/(.*)$", url
  ))[[1]]
  if (length(m) > 0) {
    roots <- paste0(
      "https://raw.githubusercontent.com/", m[2], "/", m[3], "/",
      c("main/docs", "master/docs", "main", "master")
    )
    return(get_md_candidates(roots, m[4]))
  }
  character(0)
}

#' Get the Markdown source of an evaluation page
#'
#' @return NULL if the source cannot be found, else a page, see 'get_page'
get_md_page <- function(url) {
  for (candidate in get_md_source_candidates(url)) {
    md <- get_text(candidate)
    if (is.null(md)) next
    message("  using ", candidate)
    is_github <- grepl("^https://github\\.com/", url)
    is_folder_page <- basename(candidate) %in% c("README.md", "index.md")
    # Links in 'x.md' are relative to its folder,
    # where 'x.md' is shown as the web page 'x/'
    public_base <- if (is_github || !is_folder_page) {
      sub("[^/]*/?$", "", url)
    } else {
      with_slash(url)
    }
    source_base <- if (grepl("^https?://", candidate)) {
      sub("[^/]*$", "", candidate)
    } else {
      dirname(candidate)
    }
    return(list(
      format = "md", text = md,
      source_base = source_base, public_base = public_base
    ))
  }
  NULL
}

#' Get an evaluation page
#'
#' @return NULL if the page cannot be found, else a list with
#'  - format: 'html' or 'md'
#'  - text: the content of the page
#'  - source_base: base URL or folder to read linked files from
#'  - public_base: base URL to show to the user
get_page <- function(url) {
  is_github <- grepl("^https://github\\.com/", url)
  is_naiss <- grepl("^https://hpc\\.pages\\.naiss\\.se/", url)
  if (!is_github && !(is_naiss && use_local_gitlabs)) {
    html <- get_url_text(with_slash(url))
    if (!is.null(html)) {
      return(list(
        format = "html", text = html,
        source_base = with_slash(url), public_base = with_slash(url)
      ))
    }
  }
  get_md_page(url)
}

#' Convert a page to blocks of text in order of appearance
#'
#' @return a data frame with columns
#'  - type: 'heading', 'bullet' or 'paragraph'
#'  - level: heading level, NA for others
#'  - text: the text
#'  - anchor: the anchor of the heading, NA for others
#'  - links: the links in the text, separated by spaces
page_to_blocks <- function(page) {
  if (page$format == "html") {
    return(html_to_blocks(page$text))
  }
  md_to_blocks(page$text)
}

html_to_blocks <- function(html) {
  doc <- xml2::read_html(html)
  xml2::xml_remove(
    xml2::xml_find_all(doc, "//a[contains(@class, 'headerlink')]")
  )
  content <- xml2::xml_find_first(doc, "//article")
  if (inherits(content, "xml_missing")) {
    content <- xml2::xml_find_first(doc, "//body")
  }
  nodes <- xml2::xml_find_all(content, paste(
    ".//h1", ".//h2", ".//h3", ".//h4",
    ".//li[not(ancestor::li)]", ".//p[not(ancestor::li)]",
    sep = " | "
  ))
  names <- xml2::xml_name(nodes)
  links <- vapply(nodes, function(node) {
    hrefs <- xml2::xml_attr(xml2::xml_find_all(node, ".//a"), "href")
    paste(hrefs, collapse = " ")
  }, "")
  link_texts <- vapply(nodes, function(node) {
    paste(xml2::xml_text(xml2::xml_find_all(node, ".//a")), collapse = "")
  }, "")
  texts <- trimws(gsub("\\s+", " ", xml2::xml_text(nodes)))
  is_heading <- grepl("^h[1-4]$", names)
  blocks <- data.frame(
    type = ifelse(
      is_heading, "heading", ifelse(names == "li", "bullet", "paragraph")
    ),
    level = suppressWarnings(as.integer(sub("^h", "", names))),
    text = texts,
    anchor = ifelse(is_heading, xml2::xml_attr(nodes, "id"), NA_character_),
    links = links
  )
  # A bullet that is only a link, or that links to a local file,
  # is not feedback
  has_local_link <- grepl("(^| )(?!https?://|#)[^ ]+", links, perl = TRUE)
  blocks$is_link_only <- (nzchar(link_texts) & trimws(link_texts) == texts) |
    has_local_link
  blocks
}

md_to_blocks <- function(md) {
  lines <- strsplit(md, "\r?\n")[[1]]
  is_fence <- grepl("^\\s*```", lines)
  in_code_block <- cumsum(is_fence) %% 2 == 1
  keep <- !is_fence & trimws(lines) != ""
  lines <- lines[keep]
  in_code_block <- in_code_block[keep]
  types <- ifelse(grepl("^\\s", lines), "continuation", "paragraph")
  types[!in_code_block & grepl("^[-*+] ", lines)] <- "bullet"
  types[!in_code_block & grepl("^#+ ", lines)] <- "heading"
  # An indented line continues the previous bullet or paragraph
  block_ids <- cumsum(types != "continuation")
  owner_types <- types[types != "continuation"][pmax(block_ids, 1)]
  is_orphan <- types == "continuation" &
    (block_ids == 0 | owner_types == "heading")
  types[is_orphan] <- "paragraph"
  block_ids <- cumsum(types != "continuation")
  texts <- trimws(sub("^(#+|[-*+]) ", "", lines))
  texts <- vapply(split(texts, block_ids), paste, "", collapse = " ")
  first_lines <- lines[types != "continuation"]
  types <- types[types != "continuation"]
  levels <- ifelse(
    types == "heading", nchar(sub(" .*", "", first_lines)), NA_integer_
  )
  link_regex <- "(?<=\\]\\()[^)]+(?=\\))"
  links <- vapply(regmatches(texts, gregexpr(link_regex, texts, perl = TRUE)),
    paste, "", collapse = " "
  )
  data.frame(
    type = types,
    level = levels,
    text = texts,
    anchor = ifelse(
      types == "heading", heading_to_anchor(texts), NA_character_
    ),
    links = gsub("^<|>$", "", links),
    is_link_only = grepl("^\\[[^]]*\\]\\([^)]*\\)$", texts)
  )
}

#' Determine the feedback type from a filename or heading
get_feedback_type <- function(text) {
  if (grepl("pace|tempo", text, ignore.case = TRUE)) "pace" else "any feedback"
}

#' Collect the feedback from the .txt files linked to by a page
collect_txt_feedback <- function(page, blocks) {
  links <- unlist(strsplit(blocks$links, " "))
  links <- unique(links[grepl("\\.txt$", links)])
  links <- links[!basename(links) %in% non_feedback_txt_filenames]
  results <- list()
  for (link in links) {
    text <- get_text(resolve_link(link, page$source_base))
    public_url <- resolve_link(link, page$public_base)
    if (is.null(text)) {
      message("  cannot read ", public_url)
      next
    }
    lines <- trimws(strsplit(text, "\r?\n")[[1]])
    lines <- lines[lines != "" & lines != "NA" & !is_ignored_line(lines)]
    message("  ", basename(link), ": ", length(lines), " learners")
    if (length(lines) == 0) next
    results[[length(results) + 1]] <- data.frame(
      url = public_url,
      feedback_type = get_feedback_type(basename(link)),
      feedback = lines
    )
  }
  do.call(rbind, results)
}

#' Is a bullet not the feedback of a learner?
#'
#' These are not:
#'  - numbers, e.g. '5' or '3/4'
#'  - counts and statistics, e.g. 'Yes: 6x', 'Success score: ~80%'
#'    or '**Mean:** 4.3'
#'  - links to local files, e.g. 'script used: [analyse.R](analyse.R)'
#'  - task lists, e.g. '[ ] More code examples'
#'  - metadata, e.g. 'Number of evaluation results: 12'
#'  - notes and replies of teachers, e.g. 'TODO: mention this tomorrow',
#'    'Richèl: I am happy to hear this!' or 'We agree that ...'
is_not_feedback <- function(text) {
  grepl("^[0-9/ .,+-]*$", text) |
    grepl("^[^:]{1,40}:\\s*\\S{0,15}$", text) |
    grepl("^\\*\\*[^*]+:\\*\\*", text) |
    grepl("\\]\\((?!https?://)[^)]*\\)", text, perl = TRUE) |
    grepl("^\\[[ xX]\\] ", text) |
    grepl("^Number of ", text) |
    is_teacher_note(text)
}

#' Is a text a note or reply of a teacher, e.g. 'TODO: mention this',
#' 'Richèl: I am happy to hear this!' or 'We agree that ...'?
is_teacher_note <- function(text) {
  teacher_reply <- paste0(
    "^(Richèl|Richel|Björn|Bjorn|Lars|Pavlin|Jayant|Birgitte|Diana|",
    "Marcus|Meike|Martin|Pedro|Rebecca)\\s*:"
  )
  grepl(teacher_reply, text) |
    grepl("^(TODO|Already done)\\b", text) |
    grepl("^We (agree|think|don.?t|often|will|should)\\b", text)
}

#' Is a heading above content that is not the feedback of learners,
#' e.g. 'Data', 'Results', 'Confidence report' or the notes of teachers,
#' e.g. 'Action points by teachers' or 'Feedback from another teacher'?
is_non_feedback_heading <- function(heading) {
  heading <- tolower(strip_md_links(heading))
  teacher_notes <- paste0(
    "teachers only|by teachers?\\b|from another teacher|action points|",
    "reflection points|teacher reflection"
  )
  heading %in% c("data", "raw data", "results", "analysis", "charts") |
    grepl("confidence|success score", heading) |
    grepl(teacher_notes, heading)
}

#' Collect the feedback from the bulleted lists below headings
collect_inline_feedback <- function(page, blocks) {
  # Only consider content below a heading of level 2 or more
  heading_index <- cumsum(blocks$type == "heading")
  heading_index[heading_index == 0] <- NA
  headings <- blocks[blocks$type == "heading", ]
  blocks$heading <- headings$text[heading_index]
  blocks$heading_level <- headings$level[heading_index]
  blocks$anchor <- headings$anchor[heading_index]
  below_heading <- !is.na(blocks$heading_level) & blocks$heading_level >= 2 &
    !is_non_feedback_heading(ifelse(is.na(blocks$heading), "", blocks$heading))
  is_feedback <- blocks$type == "bullet" & below_heading &
    !blocks$is_link_only & !is_not_feedback(blocks$text) &
    !is_ignored_line(blocks$text)
  feedback <- blocks[is_feedback, ]
  if (nrow(feedback) > 0) {
    message("  inline: ", nrow(feedback), " learners")
    return(data.frame(
      url = paste0(page$public_base, "#", feedback$anchor),
      feedback_type = vapply(feedback$heading, get_feedback_type, ""),
      feedback = feedback$text
    ))
  }
  has_text <- any(
    blocks$type == "paragraph" & below_heading & !blocks$is_link_only
  )
  if (has_text) {
    message("  only inline feedback found")
    return(data.frame(
      url = page$public_base,
      feedback_type = "any feedback",
      feedback = inline_feedback_text
    ))
  }
  NULL
}

#' Collect the feedback of one evaluation
#'
#' @param url the URL of the evaluation, NA if there is none
collect_feedback <- function(url) {
  no_feedback <- data.frame(
    url = ifelse(is.na(url), "", url),
    feedback_type = "any feedback",
    feedback = no_feedback_text
  )
  if (is.na(url)) {
    message("  no evaluation")
    return(no_feedback)
  }
  if (grepl("\\.(csv|xlsx|pdf)$", url, ignore.case = TRUE)) {
    message("  evaluation is a .", tools::file_ext(url), " file")
    return(no_feedback)
  }
  page <- get_page(url)
  if (is.null(page)) {
    message("  cannot get evaluation page")
    return(no_feedback)
  }
  blocks <- page_to_blocks(page)
  feedback <- collect_txt_feedback(page, blocks)
  if (!is.null(feedback)) {
    return(feedback)
  }
  feedback <- collect_inline_feedback(page, blocks)
  if (!is.null(feedback)) {
    return(feedback)
  }
  message("  no feedback found")
  no_feedback
}

main <- function() {
  overview <- read_overview(overview_url)
  is_ignored <- grepl(ignored_courses_regex, overview$course_name)
  message("Ignoring ", sum(is_ignored), " courses")
  overview <- overview[!is_ignored, ]
  results <- list()
  for (i in seq_len(nrow(overview))) {
    row <- overview[i, ]
    message(row$course_date, " ", row$course_name, ": ", row$url)
    feedback <- collect_feedback(row$url)
    results[[i]] <- cbind(
      course_name = row$course_name,
      course_date = row$course_date,
      feedback
    )
  }
  table <- do.call(rbind, results)
  table$feedback <- correct_names(table$feedback)
  write.csv(table, output_filename, row.names = FALSE, fileEncoding = "UTF-8")
  message("Wrote ", nrow(table), " rows to ", output_filename)
}

# Run only when called as a script, not when sourced
if (sys.nframe() == 0) {
  main()
}
