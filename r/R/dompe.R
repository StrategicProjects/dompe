# Client for the municipal official gazettes of Pernambuco. Addresses and limits
# live in inst/api.json and the catalogue of entities in inst/entidades_amupe.tsv
# (copies of spec/, the single source shared with the Python package).
# Only ASCII in this file: accented characters are written as \uXXXX.

.state <- new.env(parent = emptyenv())

dom_spec <- function() {
  if (is.null(.state$spec)) {
    file <- system.file("api.json", package = "dompe", mustWork = TRUE)
    .state$spec <- jsonlite::fromJSON(file, simplifyVector = FALSE)
  }
  .state$spec
}

amupe_base <- function() dom_spec()$fontes$amupe$site
recife_api <- function() dom_spec()$fontes$recife$api
recife_site <- function() dom_spec()$fontes$recife$site
jaboatao_site <- function() dom_spec()$fontes$jaboatao$site
camaragibe_site <- function() dom_spec()$fontes$camaragibe$site
caruaru_site <- function() dom_spec()$fontes$caruaru$site
petrolina_site <- function() dom_spec()$fontes$petrolina$site
scc <- "santa-cruz-do-capibaribe"
scc_site <- function() dom_spec()$fontes[[scc]]$site

abort_dompe <- function(class, msg) {
  cli::cli_abort("{msg}", class = c(class, "dompe_error"), call = NULL)
}

inform_dompe <- function(msg) {
  if (isTRUE(getOption("dompe.quiet", FALSE))) return(invisible())
  cli::cli_alert_info("{msg}")
}

as_date <- function(x) {
  if (inherits(x, "POSIXt")) return(as.Date(x))
  if (inherits(x, "Date")) return(x)
  x <- as.character(x)
  for (f in c("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y")) {
    d <- as.Date(x, format = f)
    # as.Date() reads "04-12-2026" as year 4 under %Y-%m-%d; require a plausible year
    if (!is.na(d) && as.integer(format(d, "%Y")) >= 1900) return(d)
  }
  abort_dompe("dompe_date", paste0("unrecognised date: ", x, " (use YYYY-MM-DD or DD/MM/YYYY)"))
}

user_agent <- function() {
  getOption("dompe.user_agent", "dompe-r/0.0.0.9000 (unofficial client; reads municipal official gazettes)")
}

# ---- requests ---------------------------------------------------------------

# Seconds between requests to a host: options(dompe.interval), never under the
# rhythm api.json sets for the source (3 s for AMUPE).
interval_for <- function(url) {
  base <- getOption("dompe.interval", dom_spec()$ritmo_padrao_s)
  floor <- getOption("dompe.amupe_interval", dom_spec()$fontes$amupe$ritmo_s)
  if (startsWith(url, amupe_base())) max(base, floor) else base
}

# A response worth retrying: 5xx or 429.
is_transient <- function(resp) {
  status <- httr2::resp_status(resp)
  status == 429 || status >= 500
}

# How long to wait before retrying: what the site asks for in Retry-After, or
# options(dompe.wait_429), 120 s, on a 429 without it; 5 s on a 5xx.
wait_after <- function(resp) {
  if (httr2::resp_status(resp) != 429) return(5)
  asked <- suppressWarnings(as.numeric(httr2::resp_header(resp, "retry-after")))
  if (length(asked) == 1 && !is.na(asked)) return(asked)
  getOption("dompe.wait_429", 120)
}

dom_get <- function(url, query = list(), method = "GET") {
  if (length(url) != 1 || !grepl("^https?://[^/]", url)) {
    abort_dompe("dompe_argument", paste0(url, ": only http and https addresses are requested"))
  }
  host <- sub("^https?://([^/]+).*$", "\\1", url)
  req <- httr2::request(url)
  if (length(query)) req <- httr2::req_url_query(req, !!!query)
  req <- httr2::req_method(req, method)
  req <- httr2::req_user_agent(req, user_agent())
  req <- httr2::req_timeout(req, getOption("dompe.timeout", 60))
  pause <- interval_for(url)
  if (pause > 0) req <- httr2::req_throttle(req, capacity = 1, fill_time_s = pause, realm = host)
  req <- httr2::req_retry(req, max_tries = getOption("dompe.max_tries", 4),
                          is_transient = is_transient, after = wait_after)
  req <- httr2::req_error(req, is_error = function(resp) FALSE)
  resp <- httr2::req_perform(req)
  status <- httr2::resp_status(resp)
  if (status == 403) abort_dompe("dompe_blocked", paste0(url, ": the site refused the request (403)"))
  if (status == 404) abort_dompe("dompe_not_found", paste0(url, ": not found (404)"))
  if (status == 429) abort_dompe("dompe_rate_limited", paste0(url, ": the site keeps asking to wait (429)"))
  if (status >= 400) abort_dompe("dompe_http", paste0(url, ": HTTP ", status))
  resp
}

body_text <- function(resp) httr2::resp_body_string(resp, encoding = "UTF-8")

# ---- text -------------------------------------------------------------------

squish <- function(x) trimws(gsub("\\s+", " ", x))

#' Plain text of an HTML fragment
#'
#' One paragraph per line; table cells are separated by `" | "`.
#'
#' @param html A string with HTML.
#' @return A string.
#' @export
#' @examples
#' dom_html_to_text("<p>um</p><p>dois</p>")
dom_html_to_text <- function(html) {
  x <- gsub("(?is)<(script|style)\\b.*?</\\1>", " ", html, perl = TRUE)
  x <- gsub("[\r\n]+", " ", x)
  x <- gsub("(?i)</t[dh]\\s*>", " | ", x, perl = TRUE)
  block <- "p|div|br|tr|li|ul|ol|table|h[1-6]|section|article|header|footer|blockquote|pre|hr|dt|dd"
  x <- gsub(paste0("(?i)</?(", block, ")\\b[^>]*>"), "\n", x, perl = TRUE)
  x <- gsub("<[^>]+>", "", x)
  doc <- xml2::read_html(paste0("<html><body><pre>", x, "</pre></body></html>"), encoding = "UTF-8")
  x <- xml2::xml_text(xml2::xml_find_first(doc, "//pre"))
  clean_lines(x)
}

br_date <- function(x) as.Date(trimws(x), format = "%d/%m/%Y")

# ---- catalogue --------------------------------------------------------------

strip_accents <- function(x) {
  chartr(
    "\u00e1\u00e0\u00e2\u00e3\u00e4\u00e9\u00e8\u00ea\u00eb\u00ed\u00ec\u00ee\u00ef\u00f3\u00f2\u00f4\u00f5\u00f6\u00fa\u00f9\u00fb\u00fc\u00e7\u00f1",
    "aaaaaeeeeiiiiooooouuuucn",
    tolower(x)
  )
}

slug <- function(name) {
  n <- trimws(name)
  consortium <- grepl(" - ", n, fixed = TRUE) & !grepl("^munic", n, ignore.case = TRUE)
  n[consortium] <- sub("^.* - ", "", n[consortium])
  n <- strip_accents(n)
  n <- sub("^municipio\\s+(de|do|da|dos|das)\\s+", "", n)
  gsub("^-+|-+$", "", gsub("[^a-z0-9]+", "-", n))
}

entities_tibble <- function(id, nome) {
  amupe <- tibble::tibble(sigla = slug(nome), nome = nome, fonte = "amupe", id = as.integer(id))
  own <- tibble::tibble(
    sigla = c("recife", "jaboatao-dos-guararapes", "camaragibe", "caruaru", "petrolina", scc),
    nome = c("Recife", "Jaboat\u00e3o dos Guararapes", "Camaragibe (e-DOM)", "Caruaru", "Petrolina",
             "Santa Cruz do Capibaribe (di\u00e1rio pr\u00f3prio)"),
    fonte = c("recife", "jaboatao", "camaragibe", "caruaru", "petrolina", scc),
    id = NA_integer_
  )
  out <- rbind(amupe, own)
  out[order(out$sigla, out$fonte), ]
}

parse_entities <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  opts <- xml2::xml_find_all(doc, "//select[@id='busca_avancada_entidade']/option[@value!='']")
  if (length(opts) < 50) {
    abort_dompe("dompe_format", paste0("list of entities too short (", length(opts), ")"))
  }
  entities_tibble(xml2::xml_attr(opts, "value"), squish(xml2::xml_text(opts)))
}

#' Catalogue of entities and sources
#'
#' The municipalities and consortia the package knows, with the source of each
#' one: `"amupe"` for the gazette of AMUPE, or the municipality's own gazette
#' (`"recife"`, `"jaboatao"`, `"camaragibe"`, `"caruaru"`, `"petrolina"`,
#' `"santa-cruz-do-capibaribe"`). Camaragibe appears twice because
#' it publishes in both.
#'
#' @param refresh If `TRUE`, reads the current list of AMUPE entities from the
#'   site (one request) instead of the copy shipped with the package.
#' @return A tibble with columns `sigla`, `nome`, `fonte` and `id` (the AMUPE
#'   identifier).
#' @export
#' @examples
#' dom_entities()
dom_entities <- function(refresh = FALSE) {
  if (isTRUE(refresh)) {
    return(parse_entities(body_text(dom_get(paste0(amupe_base(), "/pesquisar")))))
  }
  if (is.null(.state$entities)) {
    file <- system.file("entidades_amupe.tsv", package = "dompe", mustWork = TRUE)
    raw <- utils::read.delim(file, header = FALSE, sep = "\t", quote = "", encoding = "UTF-8",
                             col.names = c("id", "nome"), stringsAsFactors = FALSE)
    .state$entities <- entities_tibble(raw$id, trimws(raw$nome))
  }
  .state$entities
}

#' @rdname dom_entities
#' @param atualizar Same as `refresh`.
#' @export
dom_entidades <- function(atualizar = FALSE) dom_entities(refresh = atualizar)

#' The 14 municipalities of the Recife Metropolitan Region
#'
#' As in art. 1 of state Complementary Law 382/2018, amended by Complementary
#' Law 426/2020.
#'
#' @return A character vector of slugs (column `sigla` of [dom_entities()]).
#' @export
#' @examples
#' dom_rmr()
dom_rmr <- function() {
  c("abreu-e-lima", "aracoiaba", "cabo-de-santo-agostinho", "camaragibe", "igarassu",
    "ilha-de-itamaraca", "ipojuca", "itapissuma", "jaboatao-dos-guararapes", "moreno",
    "olinda", "paulista", "recife", "sao-lourenco-da-mata")
}

#' Find an entity
#'
#' @param name Slug, name (accents and case do not matter) or AMUPE identifier.
#' @param source Restrict to one source, such as `"amupe"`.
#' @return The matching rows of [dom_entities()], one per source. An unknown or
#'   ambiguous name is an error.
#' @export
#' @examples
#' dom_find_entity("Olinda")
#' dom_find_entity("camaragibe")
dom_find_entity <- function(name, source = NULL) {
  cat <- dom_entities()
  if (!is.null(source)) cat <- cat[cat$fonte == source, ]
  name <- as.character(name)
  target <- slug(name)
  hit <- cat[cat$sigla == target | (!is.na(cat$id) & as.character(cat$id) == trimws(name)), ]
  if (nrow(hit)) return(hit)
  slugs <- if (nzchar(target)) unique(cat$sigla[grepl(target, cat$sigla, fixed = TRUE)]) else character()
  if (length(slugs) == 1) return(cat[cat$sigla == slugs, ])
  if (length(slugs) > 1) {
    abort_dompe("dompe_entity", paste0("'", name, "' is ambiguous: ", paste(slugs, collapse = ", ")))
  }
  abort_dompe("dompe_entity", paste0("unknown entity: '", name, "' (see dom_entities())"))
}

#' @rdname dom_find_entity
#' @param nome Same as `name`.
#' @param fonte Same as `source`.
#' @export
dom_achar_entidade <- function(nome, fonte = NULL) dom_find_entity(nome, source = fonte)

amupe_id <- function(entity) {
  if (is.numeric(entity)) return(as.integer(entity))
  dom_find_entity(entity, source = "amupe")$id[1]
}

# ---- AMUPE ------------------------------------------------------------------

empty_items <- function() {
  tibble::tibble(codigo = character(), titulo = character(), entidade = character(),
                 orgao = character(), data = as.Date(character()), edicao = character(),
                 url = character())
}

item_url <- function(code) paste0(amupe_base(), "/materia/", toupper(code))

first_text <- function(node, xpath) {
  found <- xml2::xml_find_first(node, xpath)
  out <- squish(xml2::xml_text(found))
  out[is.na(out)] <- ""
  out
}

# Total announced by a search page (2001 when over the cap) and the acts on it.
parse_list <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  if (length(xml2::xml_find_all(doc, "//*[@id='busca_avancada_pagina']")) == 0) {
    abort_dompe("dompe_format", "search page without the expected form")
  }
  count <- xml2::xml_find_all(doc, "//p[contains(@class,'busca-avancada__resumo')]/strong")
  if (length(count) < 3) return(list(total = 0L, items = empty_items()))
  total <- as.integer(gsub("\\D", "", xml2::xml_text(count[[3]])))
  cards <- xml2::xml_find_all(doc, "//li[contains(@class,'materia-card')]")
  link <- xml2::xml_find_first(cards, ".//h2[contains(@class,'materia-card__titulo')]/a")
  code <- toupper(sub("^.*/materia/", "", xml2::xml_attr(link, "href")))
  when <- br_date(first_text(cards, ".//dt[starts-with(normalize-space(.),'Circula')]/following-sibling::dd[1]"))
  if (length(cards) == 0 || anyNA(code) || anyNA(when)) {
    abort_dompe("dompe_format", "act cards without title or circulation date")
  }
  items <- tibble::tibble(
    codigo = code,
    titulo = squish(xml2::xml_text(link)),
    entidade = first_text(cards, ".//span[contains(@class,'materia-card__entidade')]"),
    orgao = first_text(cards, ".//span[contains(@class,'materia-card__orgao')]"),
    data = when,
    edicao = first_text(cards, ".//dt[starts-with(normalize-space(.),'Edi')]/following-sibling::dd[1]"),
    url = item_url(code)
  )
  list(total = total, items = items)
}

parse_item <- function(page, code) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  body <- xml2::xml_find_first(doc, "//div[@id='materia']")
  if (inherits(body, "xml_missing")) {
    abort_dompe("dompe_format", paste0("act ", code, ": body not found"))
  }
  html <- paste(as.character(xml2::xml_contents(body)), collapse = "")
  # the footer "Publicado por: ... / Codigo Identificador" is not part of the act
  sign <- xml2::xml_find_all(body, "./div[@align='right'][b[contains(.,'Publicado por')]]")
  xml2::xml_remove(sign)
  text <- dom_html_to_text(paste(as.character(xml2::xml_contents(body)), collapse = ""))
  footer <- xml2::xml_find_first(doc, "//dl[contains(@class,'verificacao__dados')]")
  tibble::tibble(
    codigo = toupper(code),
    entidade = first_text(doc, "//h1[contains(@class,'documento__entidade')]"),
    orgao = first_text(doc, "//p[contains(@class,'documento__orgao')]"),
    data = br_date(first_text(footer, "./dt[starts-with(normalize-space(.),'Publicada')]/following-sibling::dd[1]")),
    edicao = first_text(footer, "./dt[starts-with(normalize-space(.),'Edi')]/following-sibling::dd[1]"),
    texto = text,
    html = html,
    url = item_url(code)
  )
}

search_page <- function(entity, start, end, page, text, order) {
  query <- list(
    `busca_avancada[texto]` = text,
    `busca_avancada[titulo]` = "",
    `busca_avancada[entidade]` = if (is.null(entity)) "" else as.character(entity),
    `busca_avancada[orgao]` = "",
    `busca_avancada[dataInicio]` = format(start, "%Y-%m-%d"),
    `busca_avancada[dataFim]` = format(end, "%Y-%m-%d"),
    `busca_avancada[ordenacao]` = order,
    `busca_avancada[pagina]` = as.character(page)
  )
  parse_list(body_text(dom_get(paste0(amupe_base(), "/pesquisar"), query)))
}

# All acts of an entity in a period; a period over the cap of the site is split.
list_all <- function(entity, start, end, text) {
  spec <- dom_spec()$fontes$amupe
  first <- search_page(entity, start, end, 1, text, "antiga")
  if (first$total > spec$teto_por_consulta) {
    if (start >= end) {
      abort_dompe("dompe_format", paste0("more than ", spec$teto_por_consulta, " acts in a single day (", start, ")"))
    }
    mid <- start + as.integer(end - start) %/% 2
    return(rbind(list_all(entity, start, mid, text), list_all(entity, mid + 1, end, text)))
  }
  pages <- list(first$items)
  last <- ceiling(first$total / spec$por_pagina)
  if (last >= 2) for (p in 2:last) pages[[p]] <- search_page(entity, start, end, p, text, "antiga")$items
  do.call(rbind, pages)
}

#' Acts an entity published in the AMUPE gazette
#'
#' Lists every act ("materia") of an entity in a period, with its metadata
#' and without the text; use [dom_item()] for the text. Costs one request per
#' 25 acts. A period with more than 2,000 acts is split, because the site shows
#' at most that many per query.
#'
#' @param entity Slug, name or AMUPE identifier of the entity (see
#'   [dom_entities()]).
#' @param start,end First and last day, as `Date` or `"YYYY-MM-DD"` /
#'   `"DD/MM/YYYY"`. `end` defaults to today.
#' @param text Optional words the act must contain (a phrase goes in quotes).
#' @return A tibble with columns `codigo`, `titulo`, `entidade`, `orgao`,
#'   `data`, `edicao` and `url`, oldest first.
#' @export
#' @examplesIf interactive()
#' dom_items("itapissuma", "2026-12-01", "2026-12-18")
dom_items <- function(entity, start, end = Sys.Date(), text = "") {
  out <- list_all(amupe_id(entity), as_date(start), as_date(end), text)
  out[!duplicated(out$codigo), ]
}

#' @rdname dom_items
#' @param entidade,inicio,fim,texto Same as `entity`, `start`, `end`, `text`.
#' @export
dom_materias <- function(entidade, inicio, fim = Sys.Date(), texto = "") {
  dom_items(entidade, inicio, fim, texto)
}

#' Text of an AMUPE act
#'
#' @param code The 8-character identifier of the act (column `codigo` of
#'   [dom_items()]).
#' @return A one-row tibble with `codigo`, `entidade`, `orgao`, `data`, `edicao`,
#'   `texto` (plain text), `html` (the body as published) and `url`.
#' @export
#' @examplesIf interactive()
#' dom_item("28B0EDEC")$texto
dom_item <- function(code) {
  parse_item(body_text(dom_get(item_url(code))), code)
}

#' @rdname dom_item
#' @param codigo Same as `code`.
#' @export
dom_materia <- function(codigo) dom_item(codigo)

#' Word search of the AMUPE gazette
#'
#' Uses the search of the site itself, which looks into the text of the acts.
#'
#' @param text Words to look for; a phrase goes in quotes.
#' @param entity Optional entity (slug, name or AMUPE identifier).
#' @param start,end Period. Without `start`, the 365 days up to `end`.
#' @param limit Maximum number of acts to return.
#' @param order `"recente"`, `"antiga"` or `"relevancia"`.
#' @return A tibble like the one of [dom_items()].
#' @export
#' @examplesIf interactive()
#' dom_search('"guarda municipal"', entity = "ipojuca", start = "2026-01-01")
dom_search <- function(text, entity = NULL, start = NULL, end = Sys.Date(), limit = 100,
                       order = c("recente", "antiga", "relevancia")) {
  order <- match.arg(order)
  if (!nzchar(trimws(text))) {
    abort_dompe("dompe_argument", "search needs a text; use dom_items() to list an entity")
  }
  end <- as_date(end)
  start <- if (is.null(start)) end - 365 else as_date(start)
  id <- if (is.null(entity)) NULL else amupe_id(entity)
  spec <- dom_spec()$fontes$amupe
  out <- empty_items()
  page <- 1
  repeat {
    res <- search_page(id, start, end, page, text, order)
    out <- rbind(out, res$items)
    if (nrow(out) >= limit || nrow(res$items) == 0 ||
        page * spec$por_pagina >= min(res$total, spec$teto_por_consulta)) break
    page <- page + 1
  }
  utils::head(out, limit)
}

#' @rdname dom_search
#' @param texto,entidade,inicio,fim,limite,ordem Same as `text`, `entity`,
#'   `start`, `end`, `limit`, `order`.
#' @export
dom_buscar <- function(texto, entidade = NULL, inicio = NULL, fim = Sys.Date(), limite = 100,
                       ordem = c("recente", "antiga", "relevancia")) {
  dom_search(texto, entidade, inicio, fim, limite, match.arg(ordem))
}

#' Address of the PDF of the edition of an AMUPE act
#'
#' The PDF is the whole state edition in which the act came out.
#'
#' @param code Identifier of any act of the edition.
#' @return A string.
#' @export
#' @examples
#' dom_edition_pdf_url("28B0EDEC")
dom_edition_pdf_url <- function(code) {
  paste0(amupe_base(), "/download/edicao/", toupper(code))
}

#' @rdname dom_edition_pdf_url
#' @param codigo Same as `code`.
#' @export
dom_url_pdf_edicao <- function(codigo) dom_edition_pdf_url(codigo)

# ---- own gazettes -----------------------------------------------------------

empty_editions <- function() {
  tibble::tibble(fonte = character(), id = character(), data = as.Date(character()),
                 numero = character(), titulo = character(), url = character(),
                 formato = character(), url_pdf = character(), versao = character(),
                 paginas = integer())
}

or_empty <- function(x) if (is.null(x)) "" else as.character(x)

recife_editions <- function(data) {
  if (!is.list(data) || !is.null(names(data))) {
    abort_dompe("dompe_format", "recife: the list of editions is not a list")
  }
  rows <- lapply(data, function(d) {
    if (is.null(d$id) || is.null(d$data) || is.null(d$numero) || is.null(d$formato)) {
      abort_dompe("dompe_format", "recife: edition without the expected field")
    }
    kind <- or_empty(d$tipo)
    version <- or_empty(d$versao)
    tibble::tibble(
      fonte = "recife", id = as.character(d$id), data = as.Date(d$data),
      numero = paste0(d$numero, if (kind %in% c("", "ORDINARIA")) "" else paste0(" (", tolower(kind), ")")),
      titulo = or_empty(d$nome),
      url = paste0(recife_site(), "/dia/", d$data, "?edicao=", d$id),
      formato = d$formato,
      url_pdf = paste0(recife_api(), "/edicoes/", d$id, "/pdf", if (nzchar(version)) paste0("?v=", version) else ""),
      versao = version,
      paginas = if (is.null(d$paginas)) 0L else as.integer(d$paginas)
    )
  })
  if (length(rows)) do.call(rbind, rows) else empty_editions()
}

recife_text <- function(data) {
  if (!is.list(data) || !is.null(names(data))) {
    abort_dompe("dompe_format", "recife: the text of the edition is not a list")
  }
  join <- function(a, b, sep) paste(c(a, b)[nzchar(c(or_empty(a), or_empty(b)))], collapse = sep)
  out <- tibble::tibble(
    parte = vapply(data, function(m) join(m$secao, m$titulo, " \u2014 "), character(1)),
    texto = vapply(data, function(m) join(m$responsavel, m$texto, "\n"), character(1))
  )
  out[nzchar(trimws(out$texto)), ]
}

jaboatao_list <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  if (length(xml2::xml_find_all(doc, "//main")) == 0) {
    abort_dompe("dompe_format", "jaboatao: list page without the expected content")
  }
  links <- xml2::xml_find_all(doc, "//a[@href]")
  href <- xml2::xml_attr(links, "href")
  keep <- grepl("^/\\d{4}/\\d{2}/\\d{2}/[^/]", href) & !duplicated(href)
  links <- links[keep]
  href <- href[keep]
  if (length(href) == 0) return(empty_editions())
  title <- first_text(links, ".//h2")
  number <- ifelse(grepl("N[\u00bao\u00b0.]?\\s*\\d+", title),
                   sub("^.*?N[\u00bao\u00b0.]?\\s*(\\d+).*$", "\\1", title, perl = TRUE), "")
  tibble::tibble(
    fonte = "jaboatao", id = href, data = as.Date(substr(href, 2, 11), format = "%Y/%m/%d"),
    numero = number, titulo = title, url = paste0(jaboatao_site(), href),
    formato = "HTML", url_pdf = "", versao = "", paginas = 0L
  )
}

clean_lines <- function(x) {
  lines <- strsplit(gsub("\u00a0", " ", x), "\n", fixed = TRUE)[[1]]
  lines <- trimws(gsub("(\\s*\\|)+$", "", squish(lines)))
  paste(lines[nzchar(lines)], collapse = "\n")
}

# Walks the edition in document order and cuts a part at every boundary of a
# "secretaria", "tipoPublicacao" or "publicacao" block, keeping the department
# and the kind in force. Same rule as the Python package.
jaboatao_text <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  article <- xml2::xml_find_first(doc, "//main//div[contains(concat(' ', normalize-space(@class), ' '), ' article ')]")
  if (inherits(article, "xml_missing")) {
    abort_dompe("dompe_format", "jaboatao: edition page without the text block")
  }
  block <- c("p", "div", "br", "tr", "li", "ul", "ol", "table", "h1", "h2", "h3", "h4", "h5", "h6",
             "section", "article", "header", "footer", "blockquote", "pre", "hr", "dt", "dd")
  st <- new.env()
  st$buf <- character()
  st$dept <- ""
  st$kind <- ""
  st$parte <- character()
  st$texto <- character()
  flush <- function() {
    text <- clean_lines(paste(st$buf, collapse = ""))
    st$buf <- character()
    # the department heading alone is not a part
    if (nzchar(text) && tolower(text) != tolower(st$dept)) {
      label <- if (nzchar(st$dept) && nzchar(st$kind)) paste(st$dept, st$kind, sep = " \u2014 ") else paste0(st$dept, st$kind)
      st$parte <- c(st$parte, label)
      st$texto <- c(st$texto, text)
    }
  }
  walk <- function(node) {
    type <- xml2::xml_type(node)
    if (type == "text") {
      st$buf <- c(st$buf, xml2::xml_text(node))
      return(invisible())
    }
    if (type != "element") return(invisible())
    tag <- xml2::xml_name(node)
    if (tag %in% c("script", "style")) return(invisible())
    mark <- ""
    if (tag == "div") {
      classes <- strsplit(trimws(xml2::xml_attr(node, "class", default = "")), "\\s+")[[1]]
      mark <- intersect(c("secretaria", "tipoPublicacao", "publicacao"), classes)
      mark <- if (length(mark)) mark[1] else ""
      name <- trimws(xml2::xml_attr(node, "data-name", default = ""))
      if (nzchar(mark)) flush()
      if (mark == "secretaria") {
        st$dept <- name
        st$kind <- ""
      } else if (mark == "tipoPublicacao") {
        st$kind <- name
      }
    }
    if (tag %in% block) st$buf <- c(st$buf, "\n")
    for (child in xml2::xml_contents(node)) walk(child)
    if (nzchar(mark)) flush()
    if (mark == "secretaria") {
      st$dept <- ""
      st$kind <- ""
    } else if (mark == "tipoPublicacao") {
      st$kind <- ""
    }
    if (tag %in% c("td", "th")) {
      st$buf <- c(st$buf, " | ")
    } else if (tag %in% block) {
      st$buf <- c(st$buf, "\n")
    }
    invisible()
  }
  for (child in xml2::xml_contents(article)) walk(child)
  # what comes after the block, up to the end of <main> (the masthead)
  node <- article
  while (xml2::xml_name(node) != "main") {
    for (sib in xml2::xml_find_all(node, "following-sibling::node()")) walk(sib)
    node <- xml2::xml_parent(node)
  }
  flush()
  tibble::tibble(parte = st$parte, texto = st$texto)
}

camaragibe_editions <- function(days) {
  url <- paste0(camaragibe_site(), "/storage/edicao/edicao", format(days, "%Y-%m-%d"), ".pdf")
  tibble::tibble(
    fonte = "camaragibe", id = format(days, "%Y-%m-%d"), data = days, numero = "",
    titulo = paste0("e-DOM \u2014 Camaragibe, ", format(days, "%d/%m/%Y")), url = url,
    formato = "PDF", url_pdf = url, versao = "", paginas = 0L
  )
}

# The whole archive of Caruaru comes as JSON inside the page. Who published each
# edition (name and login) is in the JSON and is not kept.
caruaru_editions <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  items <- xml2::xml_attr(xml2::xml_find_first(doc, "//*[@id='diariosJSON']"), "data-items")
  if (is.na(items)) abort_dompe("dompe_format", "caruaru: page without the list of editions")
  data <- jsonlite::fromJSON(items, simplifyVector = FALSE)
  rows <- lapply(data, function(d) {
    f <- d$arquivo
    if (is.null(f$id) || is.null(f$name) || is.null(f$nome) || is.null(d$dataEntrada)) {
      abort_dompe("dompe_format", "caruaru: edition without the expected field")
    }
    number <- regmatches(f$nome, regexpr("\\d+", f$nome))
    tibble::tibble(
      fonte = "caruaru", id = as.character(f$id), data = as.Date(d$dataEntrada),
      numero = if (length(number)) as.character(as.integer(number)) else "",
      titulo = f$nome,
      url = paste0(caruaru_site(), "/consultar?tipo=1&data=", d$dataEntrada),
      formato = toupper(sub("^.*\\.", "", f$name)),
      url_pdf = paste0(caruaru_site(), "/download/", f$id), versao = "", paginas = 0L
    )
  })
  out <- if (length(rows)) do.call(rbind, rows) else empty_editions()
  out[order(out$data, as.integer(out$id), decreasing = TRUE), ]
}

petrolina_month <- function(page) {
  if (!grepl("Petrolina", page, fixed = TRUE) || !grepl("diarios", page, fixed = TRUE)) {
    abort_dompe("dompe_format", "petrolina: month page without the expected content")
  }
  doc <- xml2::read_html(page, encoding = "UTF-8")
  boxes <- xml2::xml_find_all(doc, "//div[contains(concat(' ', normalize-space(@class), ' '), ' box-diario ')]")
  if (length(boxes) == 0) return(empty_editions())
  full <- sub("^diario-", "", xml2::xml_attr(boxes, "id"))
  if (anyNA(full) || !all(grepl("^[A-Za-z0-9_-]+\\d{8}$", full))) {
    abort_dompe("dompe_format", "petrolina: the page has editions but none was read")
  }
  key <- substr(full, 1, nchar(full) - 8)
  # computed outside tibble(): inside it, `id` would already be the new column
  when <- as.Date(substr(full, nchar(full) - 7, nchar(full)), format = "%Y%m%d")
  title <- first_text(boxes, "./h2/text()[normalize-space(.) != ''][1]")
  number <- ifelse(grepl("Edi\\S+\\s+[0-9.]+", title),
                   gsub(".", "", sub("^.*?Edi\\S+\\s+([0-9.]+).*$", "\\1", title, perl = TRUE), fixed = TRUE), "")
  tibble::tibble(
    fonte = "petrolina", id = key, data = when,
    numero = number, titulo = title,
    url = paste0(petrolina_site(), "/diarios/previsualizar/", key),
    formato = "PDF", url_pdf = "", versao = "", paginas = 0L
  )
}

petrolina_pdf_url <- function(page) {
  found <- regmatches(page, regexpr("viewer\\.html\\?file=[^&\"']+", page))
  if (length(found) == 0) {
    abort_dompe("dompe_format", "petrolina: preview page without the address of the PDF")
  }
  url <- utils::URLdecode(sub("^.*file=", "", found))
  # the address comes from the page: only the site's own files are accepted
  if (!startsWith(url, sub("/pe/petrolina$", "/", petrolina_site()))) {
    abort_dompe("dompe_format", paste0("petrolina: the PDF is at an unexpected address: ", url))
  }
  url
}

# "17 de December de 2026" or "20 de Marco de 2020": the site mixes the two languages.
long_date <- function(x) {
  months <- c("janeiro", "fevereiro", "mar\u00e7o", "abril", "maio", "junho", "julho", "agosto",
              "setembro", "outubro", "novembro", "dezembro", "january", "february", "march",
              "april", "may", "june", "july", "august", "september", "october", "november", "december")
  rx <- "^\\s*(\\d{1,2})\\s+de\\s+(\\S+)\\s+de\\s+(\\d{4})\\s*$"
  month <- (match(tolower(sub(rx, "\\2", x)), months) - 1) %% 12 + 1
  bad <- !grepl(rx, x) | is.na(month)
  if (any(bad)) abort_dompe("dompe_format", paste0("unrecognised date: ", x[bad][1]))
  as.Date(sprintf("%s-%02d-%02d", sub(rx, "\\3", x), month, as.integer(sub(rx, "\\1", x))))
}

# Acts of one page of the list of Santa Cruz do Capibaribe, each as an edition of
# a single act. Empty past the last page.
scc_list <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  if (length(xml2::xml_find_all(doc, "//ul[contains(@class,'pagination')]")) == 0) {
    abort_dompe("dompe_format", "santa cruz do capibaribe: list page without the expected content")
  }
  links <- xml2::xml_find_all(doc, "//a[starts-with(@href,'/artigos/diariooficial/id/')][p[contains(@class,'subtitle')]]")
  if (length(links) == 0) {
    if (grepl("/artigos/diariooficial/id/", page, fixed = TRUE)) {
      abort_dompe("dompe_format", "santa cruz do capibaribe: the page has acts but none was read")
    }
    return(empty_editions())
  }
  act <- sub("^.*/id/", "", xml2::xml_attr(links, "href"))
  tibble::tibble(
    fonte = scc, id = act, data = long_date(first_text(links, "./p[contains(@class,'data')]")),
    numero = "", titulo = first_text(links, "./p[contains(@class,'subtitle')]"),
    url = paste0(scc_site(), "/artigos/diariooficial/id/", act),
    formato = "HTML", url_pdf = "", versao = "", paginas = 0L
  )
}

# The text of an act and the addresses of its attached files.
scc_act <- function(page) {
  doc <- xml2::read_html(page, encoding = "UTF-8")
  body <- xml2::xml_find_first(doc, "//div[contains(concat(' ', normalize-space(@class), ' '), ' description ')]")
  if (inherits(body, "xml_missing")) {
    abort_dompe("dompe_format", "santa cruz do capibaribe: act page without the text block")
  }
  files <- xml2::xml_attr(xml2::xml_find_all(doc, "//a[contains(@class,'btn-arquivo')][@href]"), "href")
  files <- ifelse(grepl("^https?://", files), files, paste0(scc_site(), files))
  files <- files[startsWith(files, paste0(scc_site(), "/"))]  # only the site's own files
  list(
    text = tibble::tibble(
      parte = first_text(doc, "//p[contains(@class,'subtitle')]"),
      texto = dom_html_to_text(paste(as.character(xml2::xml_contents(body)), collapse = ""))
    ),
    files = files
  )
}

# The list runs from the newest act to the oldest, 10 per page, and has no filter
# by date: find the first page that reaches the period, then walk.
scc_editions <- function(start, end) {
  pages <- new.env()
  page <- function(n) {
    key <- as.character(n)
    if (is.null(pages[[key]])) {
      url <- paste0(scc_site(), "/artigos/diariooficial/pagina/", n)
      pages[[key]] <- scc_list(body_text(dom_get(url)))
    }
    pages[[key]]
  }
  newer <- function(n) nrow(page(n)) > 0 && min(page(n)$data) > end
  lo <- 0
  hi <- 1
  while (newer(hi)) {
    lo <- hi
    hi <- hi * 2
  }
  while (hi - lo > 1) {
    mid <- (lo + hi) %/% 2
    if (newer(mid)) lo <- mid else hi <- mid
  }
  out <- empty_editions()
  while (nrow(page(hi)) > 0) {
    out <- rbind(out, page(hi))
    # the pages after this one are older still
    if (min(page(hi)$data) < start) break
    hi <- hi + 1
  }
  out <- out[out$data >= start & out$data <= end & !duplicated(out$id), ]
  out[order(out$data, as.integer(out$id), decreasing = TRUE), ]
}

#' Editions of a municipality's own gazette
#'
#' @param source `"recife"`, `"jaboatao"`, `"camaragibe"`, `"caruaru"`,
#'   `"petrolina"` or `"santa-cruz-do-capibaribe"` (which has no editions: each
#'   act comes as one).
#' @param start,end First and last day. `end` defaults to today.
#' @return A tibble with columns `fonte`, `id`, `data`, `numero`, `titulo`,
#'   `url`, `formato` (`"TEXTO"`, `"HTML"` or `"PDF"`), `url_pdf`, `versao` and
#'   `paginas`, most recent first.
#' @details Cost in requests: Recife one per year of the period, Jaboatao one
#'   per 12 editions, Camaragibe one per day (the site has no list), Caruaru a
#'   single one (about 1 MB, the whole archive), Petrolina one per month and
#'   Santa Cruz do Capibaribe one per 10 acts, plus up to about 20 to reach an
#'   old period. For Petrolina and Santa Cruz do Capibaribe `url_pdf` comes
#'   empty; [dom_pdf_url()] finds it.
#' @export
#' @examplesIf interactive()
#' dom_editions("recife", "2026-12-01")
dom_editions <- function(source = c("recife", "jaboatao", "camaragibe", "caruaru", "petrolina",
                                    "santa-cruz-do-capibaribe"),
                         start, end = Sys.Date()) {
  source <- match.arg(source)
  start <- as_date(start)
  end <- as_date(end)
  if (source == "recife") {
    first <- dom_spec()$fontes$recife$primeiro_ano
    years <- seq(as.integer(format(end, "%Y")), max(as.integer(format(start, "%Y")), first))
    out <- do.call(rbind, lapply(years, function(y) {
      resp <- dom_get(paste0(recife_api(), "/edicoes"), list(ano = y))
      recife_editions(jsonlite::fromJSON(body_text(resp), simplifyVector = FALSE))
    }))
    out <- out[out$data >= start & out$data <= end, ]
    return(out[order(out$data, decreasing = TRUE), ])
  }
  if (source == "jaboatao") {
    out <- empty_editions()
    page <- 1
    repeat {
      eds <- jaboatao_list(body_text(dom_get(paste0(jaboatao_site(), "/"), list(page = page))))
      out <- rbind(out, eds[eds$data >= start & eds$data <= end, ])
      if (nrow(eds) == 0 || min(eds$data) < start) return(out)
      page <- page + 1
    }
  }
  if (source == scc) return(scc_editions(start, end))
  if (source == "caruaru") {
    out <- caruaru_editions(body_text(dom_get(paste0(caruaru_site(), "/"))))
    return(out[out$data >= start & out$data <= end, ])
  }
  if (source == "petrolina") {
    first <- as.Date(paste0(dom_spec()$fontes$petrolina$primeiro_mes, "-01"))
    from <- max(as.Date(format(start, "%Y-%m-01")), first)
    to <- as.Date(format(end, "%Y-%m-01"))
    if (from > to) return(empty_editions())
    out <- do.call(rbind, lapply(rev(seq(from, to, by = "month")), function(m) {
      url <- paste0(petrolina_site(), "/diarios/", format(m, "%Y"), "/", as.integer(format(m, "%m")))
      petrolina_month(body_text(dom_get(url)))
    }))
    out <- out[out$data >= start & out$data <= end, ]
    number <- suppressWarnings(as.integer(out$numero))
    number[is.na(number)] <- 0L
    return(out[order(out$data, number, decreasing = TRUE), ])
  }
  start <- max(start, as.Date(dom_spec()$fontes$camaragibe$primeiro_dia))
  if (start > end) return(empty_editions())
  eds <- camaragibe_editions(rev(seq(start, end, by = "day")))
  exists <- vapply(eds$url, function(u) {
    tryCatch({
      dom_get(u, method = "HEAD")
      TRUE
    }, dompe_not_found = function(e) FALSE)
  }, logical(1))
  eds[exists, ]
}

#' @rdname dom_editions
#' @param fonte,inicio,fim Same as `source`, `start`, `end`.
#' @export
dom_edicoes <- function(fonte = c("recife", "jaboatao", "camaragibe", "caruaru", "petrolina",
                                    "santa-cruz-do-capibaribe"),
                        inicio, fim = Sys.Date()) {
  dom_editions(match.arg(fonte), inicio, fim)
}

one_edition <- function(edition) {
  if (!is.data.frame(edition) || nrow(edition) != 1 || !all(c("fonte", "id", "formato") %in% names(edition))) {
    abort_dompe("dompe_argument", "edition must be one row of dom_editions()")
  }
  edition
}

#' Text of an edition
#'
#' @param edition One row of [dom_editions()].
#' @return A tibble with `parte` and `texto`: one row per act when the source
#'   gives the acts (old Recife editions, Jaboatao), one row per page for a
#'   PDF edition, which needs the 'pdftools' package.
#' @export
#' @examplesIf interactive()
#' eds <- dom_editions("jaboatao", Sys.Date() - 7)
#' dom_edition_text(eds[1, ])
dom_edition_text <- function(edition) {
  ed <- one_edition(edition)
  if (ed$fonte == "recife" && ed$formato == "TEXTO") {
    resp <- dom_get(paste0(recife_api(), "/edicoes/", ed$id, "/texto"))
    return(recife_text(jsonlite::fromJSON(body_text(resp), simplifyVector = FALSE)))
  }
  if (ed$fonte == "jaboatao") return(jaboatao_text(body_text(dom_get(ed$url))))
  if (ed$fonte == scc) return(scc_act(body_text(dom_get(ed$url)))$text)
  if (!requireNamespace("pdftools", quietly = TRUE)) {
    abort_dompe("dompe_missing_tool", "the 'pdftools' package is needed to read the text of a PDF edition")
  }
  file <- tempfile(fileext = ".pdf")
  on.exit(unlink(file))
  dom_download_pdf(ed, file)
  pages <- trimws(pdftools::pdf_text(file))
  out <- tibble::tibble(parte = paste("p.", seq_along(pages)), texto = pages)
  out[nzchar(out$texto), ]
}

#' @rdname dom_edition_text
#' @param edicao Same as `edition`.
#' @export
dom_texto_edicao <- function(edicao) dom_edition_text(edicao)

#' Address of the PDF of an edition
#'
#' @param edition One row of [dom_editions()].
#' @return A string, empty when the edition has no PDF. For Petrolina this
#'   costs one request, because the address is on the preview page of the
#'   edition; so does Santa Cruz do Capibaribe, where it is the first file
#'   attached to the act.
#' @export
#' @examplesIf interactive()
#' eds <- dom_editions("petrolina", Sys.Date() - 7)
#' dom_pdf_url(eds[1, ])
dom_pdf_url <- function(edition) {
  ed <- one_edition(edition)
  if (ed$fonte == scc) {
    files <- scc_act(body_text(dom_get(ed$url)))$files
    return(if (length(files)) files[1] else "")
  }
  if (ed$fonte == "petrolina" && !nzchar(ed$url_pdf)) {
    return(petrolina_pdf_url(body_text(dom_get(ed$url))))
  }
  ed$url_pdf
}

#' @rdname dom_pdf_url
#' @param edicao Same as `edition`.
#' @export
dom_url_pdf <- function(edicao) dom_pdf_url(edicao)

#' Download the PDF of an edition
#'
#' @param edition One row of [dom_editions()], or the address of a PDF (such as
#'   the one from [dom_edition_pdf_url()]).
#' @param path Where to save the file.
#' @return `path`, invisibly.
#' @export
#' @examplesIf interactive()
#' dom_download_pdf(dom_edition_pdf_url("28B0EDEC"), tempfile(fileext = ".pdf"))
dom_download_pdf <- function(edition, path) {
  url <- if (is.character(edition)) edition else dom_pdf_url(edition)
  if (length(url) != 1 || !nzchar(url)) {
    abort_dompe("dompe_argument", "this edition has no PDF (it is published as HTML)")
  }
  raw <- httr2::resp_body_raw(dom_get(url))
  if (length(raw) < 4 || rawToChar(raw[1:4]) != "%PDF") {
    abort_dompe("dompe_format", paste0(url, ": the response is not a PDF"))
  }
  writeBin(raw, path)
  invisible(path)
}

#' @rdname dom_download_pdf
#' @param edicao,caminho Same as `edition`, `path`.
#' @export
dom_baixar_pdf <- function(edicao, caminho) dom_download_pdf(edicao, caminho)
