# Memo's R session: runs code blocks one after another in the global environment. See PROTOCOL.md.
local({
  token <- Sys.getenv("MEMO_TOKEN"); folder <- Sys.getenv("MEMO_DIR")
  Sys.unsetenv(c("MEMO_TOKEN", "MEMO_DIR"))
  options(warn = 1, width = 90, cli.num_colors = 1L, crayon.enabled = FALSE, device = "pdf")
  if (is.null(getOption("repos")) || getOption("repos")["CRAN"] == "@CRAN@") options(repos = c(CRAN = "https://cloud.r-project.org"))
  input <- file("stdin", "r")
  count <- 0
  rs <- "\036"

  frame <- function(kind, argument = "") { cat(rs, token, "\t", kind, "\t", argument, rs, sep = ""); flush(stdout()) }
  send <- function(kind, text) {
    count <<- count + 1
    path <- file.path(folder, paste0("r", count))
    writeLines(enc2utf8(text), path, useBytes = TRUE)
    frame(kind, path)
  }

  tools <- new.env()
  tools$readline <- function(prompt = "") { send("input", prompt); line <- readLines(input, n = 1); if (length(line)) line else "" }
  attach(tools, name = "memo", warn.conflicts = FALSE)

  plots <- function(prefix) {
    for (path in sort(Sys.glob(paste0(prefix, "*.png")))) if (file.size(path) > 0) frame("image", path)
  }

  repeat {
    line <- readLines(input, n = 1)
    if (!length(line)) break
    start <- paste0(rs, token, "\trun\t")
    if (!startsWith(line, start)) next
    path <- substring(line, nchar(start) + 1)
    count <- count + 1
    prefix <- file.path(folder, paste0("plot", count, "_"))
    grDevices::png(paste0(prefix, "%03d.png"), width = 1400, height = 950, res = 200)
    ours <- grDevices::dev.cur()
    ok <- FALSE
    tryCatch({
      code <- parse(path, encoding = "UTF-8", keep.source = TRUE)
      for (i in seq_along(code)) {
        value <- withCallingHandlers(withVisible(eval(code[[i]], globalenv())), warning = function(w) {
          call <- conditionCall(w)
          top <- is.null(call) || identical(call[[1]], quote(eval)) || identical(call[[1]], quote(withVisible))
          message("Warning", if (top) "" else paste0(" in ", deparse(call)[1]), ": ", conditionMessage(w))
          invokeRestart("muffleWarning")
        })
        if (value$visible) if (isS4(value$value)) methods::show(value$value) else print(value$value)
      }
      ok <- TRUE
    }, error = function(e) {
      call <- conditionCall(e)
      text <- gsub(path, "Block", conditionMessage(e), fixed = TRUE)
      where <- if (is.null(call) || identical(call[[1]], quote(eval)) || identical(call[[1]], quote(parse))) "Error: " else paste0("Error in ", deparse(call)[1], ": ")
      send("error", paste0(where, text))
    }, interrupt = function(e) send("error", "Stopped."))
    if (ours %in% grDevices::dev.list()) grDevices::dev.off(ours)
    plots(prefix)
    cat(rs, token, "\tdone\t", rs, sep = "", file = stderr())
    frame("done", if (ok) "ok" else "error")
  }
})
