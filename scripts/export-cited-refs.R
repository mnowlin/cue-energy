#!/usr/bin/env Rscript

# Pre-render build step.
# Scans the manuscript sources for citation keys and writes a trimmed,
# project-local `references.bib` containing only the cited entries, drawn
# from the central master bib (the source of truth). Also copies the CSL
# locally so the Quarto manuscript PDF bundler can find both inside the
# project directory.

master_bib <- "/Users/matthewnowlin/Library/CloudStorage/OneDrive-UTArlington/01-RESEARCH/Manuscript-Files/refs.bib"
master_csl <- "/Users/matthewnowlin/Library/CloudStorage/OneDrive-UTArlington/01-RESEARCH/Manuscript-Files/csl/american-political-science-association.csl"

out_bib <- "references.bib"
out_csl <- "american-political-science-association.csl"

# --- 1. Collect citation keys from every manuscript source -----------------
src <- c(
  "cue-energy.qmd",
  "cue-energy-supplemental.qmd",
  list.files("manuscript", pattern = "\\.qmd$", full.names = TRUE),
  list.files("notebooks",  pattern = "\\.qmd$", full.names = TRUE)
)
src <- src[file.exists(src)]
text <- paste(unlist(lapply(src, readLines, warn = FALSE, encoding = "UTF-8")),
              collapse = "\n")

# Pandoc citation keys: @key, where key starts alphanumeric and may contain
# internal _ : . + - . Crossref keys (@fig-*, @tbl-*, ...) are harmlessly
# included here but dropped later because they are not in the bib.
cite_pat <- "@[A-Za-z0-9][A-Za-z0-9_:.+-]*"
keys <- regmatches(text, gregexpr(cite_pat, text, perl = TRUE))[[1]]
keys <- unique(sub("^@", "", keys))
keys <- sub("[.:+-]+$", "", keys)  # trim trailing punctuation not part of key

# --- 2. Split the master bib into entries ----------------------------------
bib <- readLines(master_bib, warn = FALSE, encoding = "UTF-8")
starts <- grep("^[[:space:]]*@", bib)
ends   <- c(starts[-1] - 1L, length(bib))
entry_keys <- trimws(sub("^[[:space:]]*@[^{(]+[{(]([^,]+),?.*$", "\\1", bib[starts]))

# --- 3. Select cited entries and write the local bib -----------------------
# Journal articles (@article) omit url/urldate so the rendered references
# show a DOI rather than a URL; other entry types (reports, websites, etc.)
# keep their url field since they often have no DOI.
entry_types <- tolower(trimws(sub("^[[:space:]]*@([A-Za-z]+).*$", "\\1", bib[starts])))
url_field_pat <- "^[[:space:]]*url(date)?[[:space:]]*="

sel <- which(entry_keys %in% keys)
out_lines <- unlist(lapply(sel, function(i) {
  entry <- bib[starts[i]:ends[i]]
  if (entry_types[i] == "article") {
    entry <- entry[!grepl(url_field_pat, entry, perl = TRUE, ignore.case = TRUE)]
  }
  c(entry, "")
}))
writeLines(out_lines, out_bib, useBytes = TRUE)

# --- 4. Copy the CSL locally -----------------------------------------------
invisible(file.copy(master_csl, out_csl, overwrite = TRUE))

# --- 5. Report -------------------------------------------------------------
missing <- setdiff(keys[grepl("[0-9]", keys)], entry_keys)  # likely-real keys
message(sprintf("export-cited-refs: %d/%d cited keys matched -> %s",
                length(sel), length(entry_keys[entry_keys %in% keys]), out_bib))
if (length(missing)) {
  message("export-cited-refs: cited keys NOT found in master bib:\n  ",
          paste(sort(missing), collapse = "\n  "))
}
