fix <- function(name) {
  paste(readLines(test_path("fixtures", name), encoding = "UTF-8", warn = FALSE), collapse = "\n")
}

# Answers every request with what `answer(url, method)` returns: list(status, body).
local_site <- function(answer, env = parent.frame()) {
  calls <- new.env()
  calls$log <- character()
  withr::local_options(dompe.interval = 0, dompe.amupe_interval = 0, dompe.max_tries = 1,
                       dompe.quiet = TRUE, .local_envir = env)
  httr2::local_mocked_responses(function(req) {
    method <- if (is.null(req$method)) "GET" else req$method
    calls$log <- c(calls$log, paste(method, req$url))
    res <- answer(req$url, method)
    body <- if (is.raw(res[[2]])) res[[2]] else charToRaw(enc2utf8(res[[2]]))
    httr2::response(status_code = res[[1]], url = req$url, body = body)
  }, env = env)
  calls
}

list_page <- function(total, codes) {
  cards <- paste0(
    '<li class="materia-card"><h2 class="materia-card__titulo"><a href="/amupe/materia/', codes, '">Ato ', codes,
    '</a></h2><span class="materia-card__entidade">E</span><span class="materia-card__orgao">O</span>',
    "<dl><dt>Circula\u00e7\u00e3o</dt><dd>02/01/2025</dd><dt>Edi\u00e7\u00e3o</dt><dd>1</dd></dl></li>",
    collapse = "")
  paste0('<html><body><input id="busca_avancada_pagina"/><p class="busca-avancada__resumo"> Mostrando <strong>1</strong> a ',
         "<strong>25</strong> de <strong>", total, "</strong> mat\u00e9rias.</p><ul>", cards, "</ul></body></html>")
}

query_of <- function(url) httr2::url_parse(url)$query

test_that("the copy of the contract is current", {
  root <- test_path("..", "..", "..", "spec")
  skip_if_not(dir.exists(root))
  same <- function(a, b) identical(readLines(a, warn = FALSE), readLines(b, warn = FALSE))
  expect_true(same(file.path(root, "api.json"), system.file("api.json", package = "dompe")))
  expect_true(same(file.path(root, "entidades_amupe.tsv"), system.file("entidades_amupe.tsv", package = "dompe")))
})

test_that("catalogue, RMR and entity lookup", {
  cat <- dom_entities()
  expect_gt(nrow(cat), 190)
  expect_false(any(duplicated(cat[c("sigla", "fonte")])))
  expect_length(dom_rmr(), 14)
  expect_false("goiana" %in% dom_rmr())
  expect_true(all(dom_rmr() %in% cat$sigla))
  expect_equal(dom_find_entity("Cabo")$id, 4602L)
  expect_equal(dom_achar_entidade("S\u00e3o Louren\u00e7o da Mata")$sigla, "sao-lourenco-da-mata")
  expect_equal(dom_find_entity("1280884")$sigla, "goiana")
  expect_setequal(dom_find_entity("camaragibe")$fonte, c("amupe", "camaragibe"))
  expect_equal(dom_find_entity("Munic\u00edpio da Ilha de Itamarac\u00e1")$sigla, "ilha-de-itamaraca")
  expect_error(dom_find_entity("s\u00e3o"), class = "dompe_entity")
  expect_error(dom_find_entity("recife", source = "amupe"), class = "dompe_entity")
})

test_that("dates and text", {
  expect_equal(as_date("18/12/2026"), as.Date("2026-12-18"))
  expect_equal(as_date("2026-12-18"), as.Date("2026-12-18"))
  expect_error(as_date("ontem"), class = "dompe_date")
  html <- "<h5>T&iacute;tulo</h5><p>um&nbsp; dois</p><table><tr><td>a</td><td>b</td></tr></table><script>x</script>"
  expect_equal(dom_html_to_text(html), "T\u00edtulo\num dois\na | b")
})

test_that("AMUPE list pages are read", {
  res <- parse_list(fix("amupe_lista.html"))
  expect_equal(res$total, 121L)
  expect_equal(nrow(res$items), 25)
  it <- res$items[1, ]
  expect_equal(it$codigo, "46221025")
  expect_equal(it$data, as.Date("2026-12-18"))
  expect_equal(it$edicao, "4247")
  expect_equal(it$entidade, "Munic\u00edpio de Igarassu")
  expect_true(nzchar(it$orgao))
  expect_match(it$url, "/materia/46221025$")
  expect_equal(parse_list(fix("amupe_lista_teto.html"))$total, 2001L)
  empty <- parse_list(fix("amupe_lista_vazia.html"))
  expect_equal(empty$total, 0L)
  expect_equal(nrow(empty$items), 0)
  expect_error(parse_list("<html>fora do ar</html>"), class = "dompe_format")
})

test_that("an AMUPE act is read", {
  m <- parse_item(fix("amupe_materia.html"), "28b0edec")
  expect_equal(m$codigo, "28B0EDEC")
  expect_equal(m$data, as.Date("2026-12-18"))
  expect_equal(m$edicao, "4247")
  expect_equal(m$entidade, "MUNIC\u00cdPIO DE OLINDA")
  expect_match(m$texto, "^PREFEITURA MUNICIPAL DE OLINDA")
  expect_match(m$texto, "resolve nomear")
  expect_no_match(m$texto, "Publicado por")
  expect_match(m$html, "Publicado por")
  expect_error(parse_item("<html></html>", "X"), class = "dompe_format")
})

test_that("dom_items paginates and splits a period over the cap", {
  calls <- local_site(function(url, method) {
    q <- query_of(url)
    ini <- q[["busca_avancada[dataInicio]"]]
    end <- q[["busca_avancada[dataFim]"]]
    page <- as.integer(q[["busca_avancada[pagina]"]])
    stopifnot(q[["busca_avancada[entidade]"]] == "12392", q[["busca_avancada[ordenacao]"]] == "antiga")
    if (ini == "2025-01-01" && end == "2025-01-31") return(list(200, list_page(2001, "AA")))
    if (ini == "2025-01-01") {
      n <- if (page == 1) 25 else 5
      return(list(200, list_page(30, sprintf("A%d%02d", page, seq_len(n) - 1))))
    }
    list(200, list_page(1, "B001"))
  })
  got <- dom_items("igarassu", "2025-01-01", "31/01/2025")
  expect_equal(nrow(got), 31)
  expect_false(any(duplicated(got$codigo)))
  expect_length(calls$log, 4)
  expect_s3_class(got$data, "Date")
})

test_that("dom_item and dom_search call the site as expected", {
  local_site(function(url, method) {
    if (grepl("/materia/", url)) return(list(200, fix("amupe_materia.html")))
    q <- query_of(url)
    stopifnot(q[["busca_avancada[texto]"]] == '"guarda municipal"', q[["busca_avancada[ordenacao]"]] == "recente")
    list(200, list_page(60, sprintf("%s%02dABCDE", q[["busca_avancada[pagina]"]], 0:24)))
  })
  expect_equal(dom_item("28b0edec")$texto, dom_materia("28B0EDEC")$texto)
  expect_equal(nrow(dom_search('"guarda municipal"', limit = 40)), 40)
  expect_equal(nrow(dom_buscar('"guarda municipal"', entidade = "olinda", limite = 200)), 75)
  expect_match(dom_edition_pdf_url("28b0edec"), "/amupe/download/edicao/28B0EDEC$")
  expect_equal(dom_url_pdf_edicao("28b0edec"), dom_edition_pdf_url("28B0EDEC"))
  expect_error(dom_search("  "), class = "dompe_argument")
  expect_error(dom_search("x", order = "data"))
})

test_that("Recife editions and text are read", {
  eds <- recife_editions(jsonlite::fromJSON(fix("recife_ano.json"), simplifyVector = FALSE))
  expect_equal(eds$id[1], "3")
  expect_equal(eds$formato[1], "PDF")
  expect_equal(eds$data[1], as.Date("2026-01-06"))
  expect_equal(eds$url[1], "https://diariooficial.recife.pe.gov.br/dia/2026-01-06?edicao=3")
  expect_match(eds$url_pdf[1], "/edicoes/3/pdf\\?v=3df9b216424f$")
  parts <- recife_text(jsonlite::fromJSON(fix("recife_texto.json"), simplifyVector = FALSE))
  expect_equal(parts$parte[1], "Poder Executivo \u2014 Decretos")
  expect_match(parts$texto[1], "DECRETO N\u00ba 20.977")
  expect_error(recife_editions(list(list(id = 1))), class = "dompe_format")
  expect_error(recife_editions(list(erro = 1)), class = "dompe_format")
})

test_that("Jaboatao list and edition are read", {
  eds <- jaboatao_list(fix("jaboatao_lista.html"))
  expect_equal(nrow(eds), 12)
  expect_equal(eds$data[1], as.Date("2026-12-17"))
  expect_equal(eds$numero[1], "237")
  expect_equal(nrow(jaboatao_list(fix("jaboatao_lista_vazia.html"))), 0)
  parts <- jaboatao_text(fix("jaboatao_edicao.html"))
  expect_gt(nrow(parts), 20)
  expect_equal(parts$parte[1], "GABINETE DO PREFEITO \u2014 Decreto")
  expect_match(parts$texto[1], "^DECRETO N\u00ba 371")
  expect_equal(parts$parte[nrow(parts)], "")
  expect_error(jaboatao_text("<html><body><main></main></body></html>"), class = "dompe_format")
})

test_that("Caruaru and Petrolina are read", {
  eds <- caruaru_editions(fix("caruaru_home.html"))
  expect_equal(nrow(eds), 8)
  expect_equal(eds$data[1], as.Date("2026-12-17"))
  expect_equal(eds$numero[1], "2710")
  expect_equal(eds$url_pdf[1], "https://diariooficial.caruaru.pe.gov.br/download/2856")
  expect_equal(eds$numero[8], "1")
  expect_equal(eds$formato[eds$numero == "208"], rep("RAR", 3))
  expect_false(any(grepl("SERVIDOR", unlist(eds))))
  expect_error(caruaru_editions("<html></html>"), class = "dompe_format")
  pet <- petrolina_month(fix("petrolina_mes.html"))
  expect_equal(pet$id, c("q9jMzVWy", "wXjvAae8", "x7NQWjEW"))
  expect_equal(pet$data, as.Date(c("2014-03-31", "2014-03-28", "2014-03-27")))
  expect_equal(pet$numero, c("903", "902", "901"))
  expect_equal(pet$titulo[1], "Edi\u00e7\u00e3o 903 | Ano 4")
  expect_equal(petrolina_pdf_url(fix("petrolina_previa.html")), paste0(
    "https://doem.org.br/pe/petrolina/arquivos/download/50eb3375198464898aa849977aa94530/",
    "04f6c2408521221b6eb8adb600ab0bad.PDF"))
  expect_error(petrolina_month("<html></html>"), class = "dompe_format")
  expect_error(petrolina_pdf_url("<html></html>"), class = "dompe_format")
})

test_that("dom_editions works for Caruaru and Petrolina", {
  calls <- local_site(function(url, method) {
    if (grepl("caruaru", url)) return(list(200, fix("caruaru_home.html")))
    if (grepl("/diarios/2014/3$", url)) return(list(200, fix("petrolina_mes.html")))
    if (grepl("/diarios/2014/", url)) return(list(200, "<html>Petrolina diarios</html>"))
    if (grepl("previsualizar", url)) return(list(200, fix("petrolina_previa.html")))
    stopifnot(grepl("04f6c2408521221b6eb8adb600ab0bad.PDF$", url))
    list(200, "%PDF-1.4")
  })
  expect_equal(dom_editions("caruaru", "2026-12-16", "2026-12-18")$numero, c("2710", "2709"))
  pet <- dom_edicoes("petrolina", "2014-02-10", "2014-04-02")
  expect_equal(pet$numero, c("903", "902", "901"))
  expect_equal(sub("^.*/", "", grep("/diarios/20", calls$log, value = TRUE)), c("4", "3"))
  expect_match(dom_url_pdf(pet[1, ]), "\\.PDF$")
  file <- withr::local_tempfile(fileext = ".pdf")
  dom_download_pdf(pet[1, ], file)
  expect_equal(readBin(file, "raw", 4), charToRaw("%PDF"))
})

test_that("Santa Cruz do Capibaribe is read", {
  eds <- scc_list(fix("scc_lista.html"))
  expect_equal(nrow(eds), 10)
  expect_equal(eds$id[1], "7025")
  expect_equal(eds$data[1], as.Date("2026-12-17"))
  expect_equal(eds$titulo[1], "gabinete do prefeito - decreto municipal n\u00ba 092/2026")
  expect_equal(eds$url[1], "https://santacruzdocapibaribe.pe.gov.br/artigos/diariooficial/id/7025")
  expect_equal(nrow(scc_list(fix("scc_lista_vazia.html"))), 0)
  expect_equal(long_date(c("20 de Mar\u00e7o de 2020", "21 de February de 2020")), as.Date(c("2020-03-20", "2020-02-21")))
  act <- scc_act(fix("scc_ato.html"))
  expect_equal(act$text$parte, eds$titulo[1])
  expect_match(act$text$texto, "^DECRETO N\u00ba 092/2026, DE 17 DE DEZEMBRO DE 2026\\.")
  expect_match(act$text$texto, "PREFEITO DO MUNIC\u00cdPIO DE SANTA CRUZ DO CAPIBARIBE/PE$")
  expect_equal(nchar(act$text$texto), 1926)
  expect_equal(act$files, "https://santacruzdocapibaribe.pe.gov.br/public/files/file_6b254a49529b07.33094167_1797605961.pdf")
  expect_error(scc_list("<html></html>"), class = "dompe_format")
  expect_error(scc_act("<html></html>"), class = "dompe_format")
  expect_error(long_date("17 de Dezembruary de 2026"), class = "dompe_format")
})

test_that("Santa Cruz do Capibaribe: an old period is reached in few requests", {
  acts <- 395
  day <- function(k) as.Date("2026-12-17") - k %/% 3
  calls <- local_site(function(url, method) {
    if (grepl("/id/", url)) return(list(200, fix("scc_ato.html")))
    n <- as.integer(sub("^.*/", "", url))
    k <- seq((n - 1) * 10, min(n * 10, acts) - 1, length.out = max(0, min(n * 10, acts) - (n - 1) * 10))
    items <- paste0(
      '<a href="/artigos/diariooficial/id/', acts - k, '"><p class="subtitle text-justify">ato ', acts - k,
      '</p><p class="data">', format(day(k), "%d"), " de ", month.name[as.integer(format(day(k), "%m"))],
      " de ", format(day(k), "%Y"), "</p></a>", collapse = "")
    list(200, paste0('<html><body><div id="conteudo">', if (length(k)) items else "",
                     '<ul class="pagination"></ul></div></body></html>'))
  })
  got <- dom_editions("santa-cruz-do-capibaribe", "2026-09-01", "2026-09-10")
  k <- 0:(acts - 1)
  expect_equal(got$id, as.character(acts - k[day(k) >= as.Date("2026-09-01") & day(k) <= as.Date("2026-09-10")]))
  expect_equal(nrow(got), 30)
  expect_lte(length(calls$log), 15)
  calls$log <- character()
  expect_equal(nrow(dom_edicoes("santa-cruz-do-capibaribe", "2026-12-16", "2026-12-31")), 6)
  expect_length(calls$log, 1)
  expect_equal(nrow(dom_editions("santa-cruz-do-capibaribe", "2020-01-01", "2026-08-08")), 2)
  expect_equal(nrow(dom_editions("santa-cruz-do-capibaribe", "2019-01-01", "2019-12-31")), 0)
  expect_match(dom_edition_text(got[1, ])$texto, "^DECRETO N\u00ba 092/2026")
  expect_match(dom_pdf_url(got[1, ]), "_1797605961\\.pdf$")
})

test_that("dom_editions works for each source", {
  calls <- local_site(function(url, method) {
    if (grepl("edicoes?ano=", url, fixed = TRUE)) return(list(200, fix("recife_ano.json")))
    if (grepl("/texto$", url)) return(list(200, fix("recife_texto.json")))
    if (grepl("page=1$", url)) return(list(200, fix("jaboatao_lista.html")))
    if (grepl("page=", url)) return(list(200, fix("jaboatao_lista_vazia.html")))
    if (grepl("camaragibe", url)) return(if (grepl("2026-12-17", url)) list(200, "%PDF-1.7") else list(404, ""))
    list(200, fix("jaboatao_edicao.html"))
  })
  rec <- dom_editions("recife", "2026-12-16", "2026-12-18")
  expect_equal(rec$data, as.Date("2026-12-17"))
  jab <- dom_edicoes("jaboatao", "2026-12-16", "2026-12-18")
  expect_equal(jab$numero, c("237", "236"))
  expect_match(dom_edition_text(jab[1, ])$texto[1], "^DECRETO N\u00ba 371")
  cam <- dom_editions("camaragibe", "2026-12-16", "2026-12-18")
  expect_equal(cam$id, "2026-12-17")
  expect_equal(sum(grepl("^HEAD .*camaragibe", calls$log)), 3)
  old <- rec[1, ]
  old$formato <- "TEXTO"
  expect_equal(dom_texto_edicao(old)$parte[1], "Poder Executivo \u2014 Decretos")
  file <- withr::local_tempfile(fileext = ".pdf")
  dom_download_pdf(cam[1, ], file)
  expect_equal(readBin(file, "raw", 4), charToRaw("%PDF"))
  expect_error(dom_baixar_pdf(jab[1, ], file), class = "dompe_argument")
  expect_error(dom_editions("olinda", "2026-12-01"))
  expect_error(dom_edition_text(jab), class = "dompe_argument")
})

test_that("a refusal is an error of its own and is not worked around", {
  calls <- local_site(function(url, method) list(403, ""))
  expect_error(dom_item("AA"), class = "dompe_blocked")
  expect_length(calls$log, 1)
  local_site(function(url, method) list(404, ""))
  expect_error(dom_item("AA"), class = "dompe_not_found")
  local_site(function(url, method) list(429, ""))
  expect_error(dom_item("AA"), class = "dompe_rate_limited")
})

test_that("addresses taken from a page stay on the site and only http is requested", {
  calls <- local_site(function(url, method) list(200, "%PDF"))
  file <- withr::local_tempfile(fileext = ".pdf")
  for (bad in c("file:///etc/passwd", "ftp://x/y.pdf", "/etc/passwd")) {
    expect_error(dom_download_pdf(bad, file), class = "dompe_argument")
  }
  expect_length(calls$log, 0)
  page <- '<object data="https://doem.org.br/pdf.js/web/viewer.html?file=http%3A%2F%2F169.254.169.254%2Fx.pdf">'
  expect_error(petrolina_pdf_url(page), class = "dompe_format")
  act <- paste0('<div class="description">x</div><a href="http://127.0.0.1/a.pdf" class="btn btn-arquivo">a</a>',
                '<a href="/public/files/b.pdf" class="btn btn-arquivo">b</a>')
  expect_equal(scc_act(act)$files, "https://santacruzdocapibaribe.pe.gov.br/public/files/b.pdf")
})

test_that("retry policy and rhythm", {
  resp <- function(status, headers = list()) httr2::response(status_code = status, headers = headers)
  expect_true(is_transient(resp(429)))
  expect_true(is_transient(resp(503)))
  expect_false(is_transient(resp(403)))
  expect_false(is_transient(resp(200)))
  expect_equal(wait_after(resp(429)), 120)
  expect_equal(wait_after(resp(429, list(`Retry-After` = "900"))), 900)
  expect_equal(wait_after(resp(500)), 5)
  withr::local_options(dompe.interval = NULL, dompe.amupe_interval = NULL)
  expect_equal(interval_for("https://www.diariomunicipal.com.br/amupe/pesquisar"), 3)
  expect_equal(interval_for("https://diariooficial.jaboatao.pe.gov.br/"), 1.5)
  withr::local_options(dompe.interval = 5)
  expect_equal(interval_for("https://www.diariomunicipal.com.br/amupe/pesquisar"), 5)
})
