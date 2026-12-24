# Runs a file of R in Idle Pro, says where an error is, and is its debugger (r.part.js). The console of R reads this file, then
# asks for one expression of the program at a time (step(1), step(2)…): so the values and the warnings are printed by R itself.
local({
  viewer <- utils:::C_dataviewer
  # to the page: a letter and JSON. The answer, if there is one, is in /idle/in
  tell <- function(k, x = "null", env = NULL) invisible(.External2(viewer, env, paste0("\001", k, x)))
  answer <- function() readLines("/idle/in", n = 1L, warn = FALSE, encoding = "UTF-8")
  esc <- function(s) {
    s <- gsub("\"", "\\\"", gsub("\\", "\\\\", enc2utf8(as.character(s)), fixed = TRUE), fixed = TRUE)
    s <- gsub("\n", "\\n", gsub("\t", "\\t", gsub("\r", "\\r", s, fixed = TRUE), fixed = TRUE), fixed = TRUE)
    paste0("\"", gsub("[\001-\037]", "?", s), "\"")
  }
  arr <- function(x) paste0("[", paste(x, collapse = ","), "]")

  # --- what is shown of a value
  one <- function(v) if (is.character(v)) ifelse(is.na(v), "NA", encodeString(v, quote = "\"")) else if (is.double(v) || is.complex(v)) vapply(v, function(x) format(x, digits = 7L), "") else as.character(v)
  many <- function(l, n) { s <- cumsum(nchar(l) + 2L); k <- max(1L, sum(s < 600)); paste0(paste(l[seq_len(min(k, length(l)))], collapse = ", "), if (n > min(k, length(l))) ", \u2026" else "") }
  named <- function(l, n) if (is.null(n)) l else ifelse(nzchar(n) & !is.na(n), paste(n, "=", l), l)
  show <- function(v, d = 0L) {
    if (is.null(v)) return("NULL")
    if (is.function(v)) return(if (is.primitive(v)) "function (primitive)" else paste0("function(", paste(names(formals(v)), collapse = ", "), ")"))
    if (is.environment(v)) {
      k <- setdiff(class(v), "environment")
      n <- if (length(k)) ls(v) else character()
      n <- n[!vapply(n, function(x) bindingIsActive(x, v) || is.function(get0(x, v, inherits = FALSE)), NA)]
      return(paste0("<", if (length(k)) k[1L] else "environment", ">", if (length(n) && d < 2L) paste0(" {", many(named(vapply(n[seq_len(min(length(n), 30L))], function(x) show(get0(x, v, inherits = FALSE), d + 2L), ""), n[seq_len(min(length(n), 30L))]), length(n)), "}")))
    }
    if (isS4(v)) { n <- methods::slotNames(v); return(paste0("<", class(v)[1L], ">", if (d < 3L) paste0(" {", many(named(vapply(n, function(x) show(methods::slot(v, x), d + 1L), ""), n), length(n)), "}"))) }
    if (is.language(v)) return(paste(deparse(v, width.cutoff = 200L, nlines = 3L, control = NULL), collapse = " "))
    k <- oldClass(v)
    if (inherits(v, "data.frame")) return(paste0(length(attr(v, "row.names")), " obs. of ", length(unclass(v)), " variables: ", many(names(v), length(unclass(v)))))
    if (is.factor(v)) { l <- levels(v); n <- length(v); return(paste0("factor(", many(as.character(l[unclass(v)[seq_len(min(n, 100L))]]), n), ")")) }
    if (inherits(v, c("Date", "POSIXct", "difftime"))) { n <- length(v); s <- format(v[seq_len(min(n, 100L))]); return(if (n == 1L) s else paste0("c(", many(s, n), ")")) }
    v <- unclass(v)
    n <- length(v)
    nm <- names(v)[seq_len(min(n, 100L))]
    if (is.list(v)) {
      if (d > 3L) return("list(\u2026)")
      s <- paste0("list(", if (n) many(named(vapply(v[seq_len(min(n, 100L))], show, "", d + 1L), nm), n), ")")
      return(if (length(k)) paste0("<", k[1L], "> ", s) else s)
    }
    if (!is.atomic(v)) return(paste0("<", typeof(v), ">"))
    if (!n) return(paste0(if (typeof(v) == "double") "numeric" else typeof(v), "(0)"))
    if (is.integer(v) && n > 2L && is.null(nm) && !anyNA(v) && all(diff(v) == 1L)) return(paste0(v[1L], ":", v[n]))
    s <- one(as.vector(v)[seq_len(min(n, 100L))])
    if (n == 1L && is.null(nm)) s else paste0("c(", many(named(s, nm), n), ")")
  }
  kind <- function(v) {
    if (is.null(v)) return("NULL")
    d <- attr(v, "dim")
    paste0(class(v)[1L], if (!is.null(d)) paste0(" [", paste(d, collapse = ", "), "]") else if (is.atomic(v) && length(v) != 1L) paste0(" [", length(v), "]"))
  }

  # --- the lines of the program
  ids <- 0L; lineOf <- integer(); fileOf <- character(); want <- logical()
  hit <- list()
  fast <- FALSE; far <- -1L; lastLine <- 0L; lastRaw <- 0L; lastId <- 0L; debug <- FALSE; talking <- FALSE
  new <- function(l, f) { ids <<- ids + 1L; lineOf[ids] <<- l; fileOf[ids] <<- f; want[ids] <<- l %in% hit[[f]]; ids }
  skip <- c("quote", "bquote", "~", "expression", "substitute", "Quote")
  brace <- as.name("{")
  # the same code with a call to at(id) before every statement; what the functions print of themselves doesn't change (srcref)
  mark <- function(e, f) {
    if (!is.call(e)) return(e)
    h <- if (is.symbol(e[[1L]])) as.character(e[[1L]]) else ""
    if (h %in% skip) return(e)
    sr <- attr(e, "srcref")
    if (h == "{" && length(e) > 1L && length(sr) == length(e)) {
      out <- vector("list", 2L * length(e) - 1L); ns <- out
      out[[1L]] <- e[[1L]]; ns[[1L]] <- sr[[1L]]
      for (k in 2L:length(e)) {
        ns[[2L * k - 2L]] <- ns[[2L * k - 1L]] <- sr[[k]]
        out[[2L * k - 2L]] <- as.call(list(at, new(sr[[k]][1L], f)))
        x <- mark(e[[k]], f)
        if (!is.null(x)) out[[2L * k - 1L]] <- x
      }
      r <- as.call(out)
      attributes(r) <- attributes(e); attr(r, "srcref") <- ns
      return(r)
    }
    if (h == "function") {
      b <- e[[3L]]
      if (is.call(b) && identical(b[[1L]], brace)) e[[3L]] <- mark(b, f)
      else if (length(e) > 3L && !is.null(e[[4L]])) e[[3L]] <- as.call(list(brace, as.call(list(at, new(e[[4L]][1L], f))), mark(b, f)))
      return(e)
    }
    for (k in seq_along(e)) if (is.call(e[[k]])) e[[k]] <- mark(e[[k]], f)
    e
  }

  ours <- function(sr) if (is.null(sr)) NULL else attr(sr, "srcfile")$idle
  label <- function(call) { x <- if (is.call(call)) call[[1L]] else call; x <- paste(deparse(x, nlines = 1L), collapse = ""); if (nchar(x) > 40L) "(function)" else x }
  # the functions of the program that are running, from the last one: list(name, line, file). line, file: where the last one is
  frames <- function(line, file, calls, funs) {
    out <- list()
    for (i in rev(seq_along(calls))) {
      if (is.null(ours(attr(funs[[i]], "srcref")))) next
      out[[length(out) + 1L]] <- list(label(calls[[i]]), line, file)
      sr <- attr(calls[[i]], "srcref"); o <- ours(sr)
      # a function called by one of the library (sapply…): the line of the call that is around it
      if (is.null(o)) for (j in rev(seq_len(i - 1L))) { sr <- attr(calls[[j]], "srcref"); o <- ours(sr); if (!is.null(o) || !is.null(ours(attr(funs[[j]], "srcref")))) break }
      if (!is.null(o)) { line <- sr[1L]; file <- o } else { line <- top[[1L]]; file <- top[[2L]] }
    }
    out[[length(out) + 1L]] <- list("(global)", line, file)
    out
  }
  stackJSON <- function(l) arr(vapply(l[seq_len(min(length(l), 100L))], function(x) arr(c(esc(x[[1L]]), x[[2L]], esc(x[[3L]]))), ""))

  vars <- function(env) {
    n <- ls(env)
    if (!length(n)) return(character())
    tell("P", env = env)
    lazy <- strsplit(answer(), "\t", fixed = TRUE)[[1L]]
    fn <- logical(length(n)); out <- character(length(n))
    for (i in seq_along(n)) {
      x <- n[i]
      out[i] <- if (x %in% lazy) {
        e <- eval(call("substitute", as.name(x)), env)
        arr(c(esc(x), esc("not used yet"), esc(paste(deparse(e, nlines = 1L), collapse = ""))))
      } else if (bindingIsActive(x, env)) arr(c(esc(x), "\"\"", esc("active binding"))) else tryCatch({
        v <- get(x, envir = env, inherits = FALSE)
        fn[i] <- is.function(v)
        arr(c(esc(x), esc(kind(v)), esc(show(v))))
      }, error = function(e) arr(c(esc(x), "\"\"", esc(if (grepl("missing", conditionMessage(e))) "missing" else "can't be shown"))))
      if (i >= 100L) break
    }
    c(out[!fn & nzchar(out)], out[fn])
  }
  snapshot <- function(id, env, raw, calls, funs) {
    s <- frames(lineOf[id], fileOf[id], calls, funs)
    g <- identical(env, globalenv())
    paste0("{\"file\":", esc(fileOf[id]), ",\"line\":", lineOf[id], ",\"func\":", esc(s[[1L]][[1L]]), ",\"depth\":", length(s), ",\"raw\":", raw, ",\"thread\":0,\"locals\":", arr(vars(env)),
           ",\"globals\":", if (g) "[]" else arr(vars(globalenv())), ",\"stack\":", stackJSON(s), "}")
  }

  at <- function(id) {
    raw <- sys.nframe() - 1L
    if (fast) { if (!want[id] && raw > far) return(invisible()); fast <<- FALSE; lastLine <<- 0L }
    # an expression of the user that is being worked out runs without stopping
    if (talking || lineOf[id] == lastLine && raw == lastRaw && id != lastId) return(invisible())
    lastLine <<- lineOf[id]; lastRaw <<- raw; lastId <<- id
    talking <<- TRUE; on.exit(talking <<- FALSE)
    env <- parent.frame()
    n <- sys.parent()
    calls <- sys.calls()[seq_len(n)]; funs <- lapply(seq_len(n), sys.function)
    tell("L", snapshot(id, env, raw, calls, funs))
    repeat {
      r <- answer()
      if (r == "go") return(invisible())
      if (startsWith(r, "fast:\t")) {
        p <- strsplit(r, "\t", fixed = TRUE)[[1L]][-1L]
        far <<- as.integer(p[1L]); fast <<- TRUE
        return(invisible())
      }
      if (!startsWith(r, "eval:")) return(invisible())
      v <- tryCatch({ x <- eval(parse(text = substring(r, 6L), keep.source = FALSE), env); list(show(x), "false") }, error = function(e) list(sub("^<text>:\\d+:\\d+: ", "", strsplit(conditionMessage(e), "\n", fixed = TRUE)[[1L]][1L], perl = TRUE), "true"))
      tell("V", arr(c(esc(v[[1L]]), v[[2L]], if (v[[2L]] == "true") "null" else snapshot(id, env, raw, calls, funs))))
    }
  }

  # --- where an error is: the statement of a function that has that call
  find <- function(e, call) {
    if (!is.call(e)) return(NULL)
    if (identical(e, call, ignore.srcref = TRUE)) return(TRUE)
    sr <- attr(e, "srcref")
    for (k in seq_along(e)) if (is.call(e[[k]])) { r <- find(e[[k]], call); if (!is.null(r)) return(if (isTRUE(r) && length(sr) == length(e)) sr[[k]] else r) }
    NULL
  }
  failed <- function(e) {
    calls <- sys.calls(); funs <- lapply(seq_along(calls), sys.function)
    # without the frames of this handler
    n <- length(calls) - 1L
    while (n > 0L && identical(environment(funs[[n]]), environment(failed))) n <- n - 1L
    line <- NULL; file <- NULL; call <- conditionCall(e)
    for (i in rev(seq_len(n))) {
      sr <- attr(calls[[i]], "srcref"); o <- ours(sr); mine <- !is.null(ours(attr(funs[[i]], "srcref")))
      if (mine) {
        x <- find(body(funs[[i]]), call)
        if (!is.null(x) && !isTRUE(x)) { line <- x[1L]; file <- ours(attr(funs[[i]], "srcref")) }
        else { x <- attr(funs[[i]], "srcref"); line <- x[1L]; file <- ours(x) }
        break
      }
      if (!is.null(o)) { line <- sr[1L]; file <- o; break }
    }
    if (is.null(line)) { x <- find(top[[3L]], call); line <- if (is.null(x) || isTRUE(x)) top[[1L]] else x[1L]; file <- top[[2L]] }
    tell("X", paste0("{\"message\":", esc(conditionMessage(e)), ",\"stack\":", stackJSON(frames(line, file, calls[seq_len(n)], funs[seq_len(n)])), "}"))
  }

  # --- the program
  exprs <- list(); top <- list(0L, "", NULL)
  load <- function(path, name) {
    text <- readLines(path, warn = FALSE, encoding = "UTF-8")
    s <- srcfilecopy(path, text, isFile = TRUE); s$idle <- name
    e <- parse(text = text, srcfile = s, keep.source = TRUE)
    list(e, vapply(attr(e, "srcref"), function(x) x[1L], 1L), name)
  }
  open <- function(path, name) {
    p <- tryCatch(load(path, name), error = function(e) { tell("S", paste0("{\"file\":", esc(name), ",\"message\":", esc(conditionMessage(e)), "}")); NULL })
    if (is.null(p)) return(invisible())
    exprs <<- lapply(seq_along(p[[1L]]), function(i) list(p[[1L]][i], p[[2L]][i], if (debug) new(p[[2L]][i], name) else 0L))
    if (debug) for (i in seq_along(exprs)) { x <- exprs[[i]][[1L]]; if (is.call(x[[1L]])) { x[[1L]] <- mark(x[[1L]], name); exprs[[i]][[1L]] <<- x } }
    tell("N", length(exprs))
  }
  step <- function(i) {
    x <- exprs[[i]]
    top <<- list(x[[2L]], fileOf0, x[[1L]][[1L]])
    r <- withCallingHandlers({
      if (x[[3L]]) stopTop(x[[3L]])
      withVisible(eval(x[[1L]], globalenv()))
    }, error = failed)
    if (r$visible) r$value else invisible(r$value)
  }
  stopTop <- function(id) { f <- at; environment(f) <- list2env(list(parent.frame = function(...) globalenv(), sys.parent = function(...) 0L), parent = environment(at)); f(id) }
  fileOf0 <- ""

  # source("other.R"): with the lines of that file, and its breakpoints
  source0 <- base::source
  mine <- function(file, local = FALSE, echo = FALSE, ...) {
    p <- if (is.character(file) && length(file) == 1L && file.exists(file)) sub("^/ws/", "", normalizePath(file)) else "/"
    if (startsWith(p, "/") || echo || ...length()) return(source0(file, local = local, echo = echo, ...))
    env <- if (isTRUE(local)) parent.frame() else if (is.environment(local)) local else globalenv()
    l <- load(file, p)
    v <- list(value = NULL, visible = FALSE)
    old <- top; on.exit(top <<- old)
    for (i in seq_along(l[[1L]])) {
      x <- l[[1L]][i]
      top <<- list(l[[2L]][i], p, x[[1L]])
      if (debug && is.call(x[[1L]])) x[[1L]] <- mark(x[[1L]], p)
      if (debug) { id <- new(l[[2L]][i], p); f <- at; environment(f) <- list2env(list(parent.frame = function(...) env, sys.parent = function(...) 0L), parent = environment(at)); f(id) }
      v <- withVisible(eval(x, env))
    }
    invisible(v)
  }
  put <- function(n, v) { b <- baseenv(); unlockBinding(n, b); assign(n, v, envir = b); lockBinding(n, b) }
  put("source", mine)

  # --- plots: every page is a picture for the window of the plots
  pages <- 0L
  device <- function(...) { pages <<- pages + 1L; grDevices::png(sprintf(if (repl) "/idle/page%03d-%%03d.png" else "/idle/plot%03d-%%03d.png", pages), width = 1100, height = 800, res = 140, type = "cairo"); if (repl) grDevices::dev.control("enable") }
  repl <- FALSE; seen <- NULL
  options(device = device, keep.source = TRUE, keep.source.pkgs = FALSE, width = 80L, menu.graphics = FALSE, help_type = "text", useFancyQuotes = FALSE, warnPartialMatchDollar = FALSE)
  # in the interactive mode a plot is shown after the command that draws it
  peek <- function(...) {
    d <- grDevices::dev.cur()
    if (d > 1L && names(d) == "png") {
      p <- tryCatch(grDevices::recordPlot(), error = function(e) NULL)
      if (length(p) && !is.null(p[[1L]]) && !identical(length(p[[1L]]), seen)) {
        seen <<- length(p[[1L]]); pages <<- pages + 1L
        grDevices::png(sprintf("/idle/plot%03d-001.png", pages), width = 1100, height = 800, res = 140, type = "cairo")
        grDevices::replayPlot(p); grDevices::dev.off(); grDevices::dev.set(d)
      }
    }
    TRUE
  }
  extra <- new.env()
  extra$install.packages <- function(...) stop("R in Idle Pro has its standard packages (stats, graphics, utils, datasets, methods, grid, splines, stats4, tools): the ones of CRAN can't be installed here", call. = FALSE)

  extra$.idle <- list(run = function(path, name, bps = NULL) {
      # a script isn't at the prompt: if (!interactive()) main()
      put("interactive", function() FALSE)
      debug <<- !is.null(bps); fileOf0 <<- name
      if (debug) hit <<- bps
      open(path, name)
    }, step = step, end = function() { if (!is.null(grDevices::dev.list())) grDevices::graphics.off(); invisible() },
    repl = function() { repl <<- TRUE; addTaskCallback(peek); invisible() })
  attach(extra, name = "idle", warn.conflicts = FALSE)
})
