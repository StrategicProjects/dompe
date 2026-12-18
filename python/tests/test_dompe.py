"""Tests without network: parsers against real samples and the client with a fake transport."""

import json
import urllib.parse
from datetime import date
from pathlib import Path

import pytest

import dompe
from dompe import amupe, own
from dompe.http import Http, Response

FIX = Path(__file__).parent / "fixtures"


def fix(name: str) -> str:
    return (FIX / name).read_text(encoding="utf-8")


def fake_client(answer):
    """Client that never sleeps; ``answer(url, method)`` returns (status, body)."""
    calls, sleeps = [], []

    def fetch(url, method, headers, timeout):
        calls.append((method, url))
        status, body = answer(url, method)
        return Response(status, body if isinstance(body, bytes) else body.encode("utf-8"), {"retry-after": "60"})

    c = dompe.Client(interval=0, _fetch=fetch, _sleep=sleeps.append)
    c.http.intervals = {}
    c.calls, c.sleeps = calls, sleeps
    return c


def test_spec_copy_is_current():
    root = Path(__file__).resolve().parents[2]
    pkg = Path(dompe.__file__).parent
    assert (pkg / "api.json").read_text() == (root / "spec" / "api.json").read_text()
    assert (pkg / "entidades_amupe.tsv").read_text() == (root / "spec" / "entidades_amupe.tsv").read_text()


# ---------- catalogue

def test_catalogue_and_rmr():
    cat = dompe.catalog()
    assert len({(e.sigla, e.fonte) for e in cat}) == len(cat) > 190
    assert len(dompe.RMR) == 14 and "goiana" not in dompe.RMR
    assert set(dompe.RMR) <= {e.sigla for e in cat}
    assert dompe.find_entity("Cabo")[0].id == 4602
    assert dompe.achar_entidade("São Lourenço da Mata")[0].sigla == "sao-lourenco-da-mata"
    assert dompe.find_entity("1280884")[0].sigla == "goiana"
    assert {e.fonte for e in dompe.find_entity("camaragibe")} == {"amupe", "camaragibe"}
    with pytest.raises(KeyError):
        dompe.find_entity("são")
    with pytest.raises(KeyError):
        dompe.find_entity("recife", source="amupe")


def test_dates_and_text():
    assert dompe.as_date("18/12/2026") == dompe.as_date("2026-12-18") == date(2026, 12, 18)
    with pytest.raises(ValueError):
        dompe.as_date("ontem")
    t = dompe.html_to_text("<h5>T&iacute;tulo</h5><p>um&nbsp; dois</p><table><tr><td>a</td><td>b</td></tr></table><script>x</script>")
    assert t == "Título\num dois\na | b"


# ---------- AMUPE

def test_amupe_list():
    total, items = amupe.parse_list(fix("amupe_lista.html"))
    assert total == 121 and len(items) == 25
    it = items[0]
    assert it.codigo == "46221025" and it.data == date(2026, 12, 18) and it.edicao == "4247"
    assert it.entidade == "Município de Igarassu" and it.orgao and it.url.endswith("/materia/46221025")
    assert it.as_dict()["data"] == "2026-12-18"
    assert amupe.parse_list(fix("amupe_lista_teto.html"))[0] == 2001
    assert amupe.parse_list(fix("amupe_lista_vazia.html")) == (0, [])
    with pytest.raises(dompe.UnexpectedFormat):
        amupe.parse_list("<html>manutenção</html>")


def test_amupe_item():
    m = amupe.parse_item(fix("amupe_materia.html"), "28b0edec")
    assert m.codigo == "28B0EDEC" and m.data == date(2026, 12, 18) and m.edicao == "4247"
    assert m.entidade == "MUNICÍPIO DE OLINDA" and m.texto.startswith("PREFEITURA MUNICIPAL DE OLINDA")
    assert "Publicado por" not in m.texto and "Publicado por" in m.html
    with pytest.raises(dompe.UnexpectedFormat):
        amupe.parse_item("<html></html>", "X")


def _list_page(total, codes):
    cards = "".join(
        f'<li class="materia-card"><h2 class="materia-card__titulo"><a href="/amupe/materia/{c}">Ato {c}</a></h2>'
        f'<span class="materia-card__entidade">E</span><span class="materia-card__orgao">O</span>'
        f"<dl><dt>Circulação</dt><dd>02/01/2025</dd><dt>Edição</dt><dd>1</dd></dl></li>" for c in codes)
    return (f'<input id="busca_avancada_pagina"/><p class="busca-avancada__resumo"> Mostrando <strong>1</strong> a '
            f"<strong>25</strong> de <strong>{total}</strong> matérias.</p><ul>{cards}</ul>")


def _query(url):
    return dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query, keep_blank_values=True))


def test_items_paginates_and_splits_over_the_cap():
    def answer(url, method):
        q = _query(url)
        ini, end, page = q["busca_avancada[dataInicio]"], q["busca_avancada[dataFim]"], int(q["busca_avancada[pagina]"])
        assert q["busca_avancada[entidade]"] == "12392" and q["busca_avancada[ordenacao]"] == "antiga"
        if (ini, end) == ("2025-01-01", "2025-01-31"):
            return 200, _list_page(2001, ["AA"])
        if ini == "2025-01-01":
            return 200, _list_page(30, [f"A{page}{n:02d}" for n in range(25 if page == 1 else 5)])
        return 200, _list_page(1, ["B001"])

    c = fake_client(answer)
    got = c.items("igarassu", "2025-01-01", "31/01/2025")
    assert len(got) == 31 and len({i.codigo for i in got}) == 31 and len(c.calls) == 4
    assert c.materias("Igarassu", "2025-01-01", "2025-01-31") == got


def test_item_and_search():
    def answer(url, method):
        if "/materia/" in url:
            return 200, fix("amupe_materia.html")
        q = _query(url)
        assert q["busca_avancada[texto]"] == '"guarda municipal"' and q["busca_avancada[ordenacao]"] == "recente"
        assert q["busca_avancada[entidade]"] in ("", "4231")
        return 200, _list_page(60, [f"{q['busca_avancada[pagina]']}{n:02d}ABCDE" for n in range(25)])

    c = fake_client(answer)
    assert c.item("28b0edec").texto == c.materia("28B0EDEC").texto
    assert len(c.search('"guarda municipal"', limit=40)) == 40
    assert len(c.buscar('"guarda municipal"', entidade="olinda", limite=200)) == 75  # 3 páginas, 60 anunciados
    assert c.edition_pdf_url("28b0edec").endswith("/amupe/download/edicao/28B0EDEC")
    with pytest.raises(ValueError):
        c.search("  ")
    with pytest.raises(ValueError):
        c.search("x", order="data")


# ---------- own gazettes

def test_recife():
    eds = own.recife_editions(json.loads(fix("recife_ano.json")))
    assert eds[0].id == "3" and eds[0].formato == "PDF" and eds[0].data == date(2026, 1, 6)
    assert eds[0].url == "https://diariooficial.recife.pe.gov.br/dia/2026-01-06?edicao=3"
    assert eds[0].url_pdf.endswith("/edicoes/3/pdf?v=3df9b216424f")
    parts = own.recife_text(json.loads(fix("recife_texto.json")))
    assert parts[0].parte == "Poder Executivo — Decretos" and "DECRETO Nº 20.977" in parts[0].texto
    with pytest.raises(dompe.UnexpectedFormat):
        own.recife_editions([{"id": 1}])


def test_jaboatao():
    eds = own.jaboatao_list(fix("jaboatao_lista.html"))
    assert len(eds) == 12 and eds[0].data == date(2026, 12, 17) and eds[0].numero == "237"
    assert own.jaboatao_list(fix("jaboatao_lista_vazia.html")) == []
    parts = own.jaboatao_text(fix("jaboatao_edicao.html"))
    assert len(parts) > 20 and parts[0].parte == "GABINETE DO PREFEITO — Decreto"
    assert parts[0].texto.startswith("DECRETO Nº 371") and parts[-1].parte == ""
    with pytest.raises(dompe.UnexpectedFormat):
        own.jaboatao_text("<html></html>")


def test_caruaru():
    eds = own.caruaru_editions(fix("caruaru_home.html"))
    assert len(eds) == 8 and eds[0].data == date(2026, 12, 17) and eds[0].numero == "2710"
    assert eds[0].url_pdf == "https://diariooficial.caruaru.pe.gov.br/download/2856" and eds[0].formato == "PDF"
    assert eds[-1].data == date(2011, 12, 7) and eds[-1].numero == "1"
    assert [e.formato for e in eds if e.numero == "208"] == ["RAR"] * 3
    assert "SERVIDOR" not in repr(eds) and "login" not in repr(eds)
    with pytest.raises(dompe.UnexpectedFormat):
        own.caruaru_editions("<html></html>")


def test_petrolina():
    eds = own.petrolina_month(fix("petrolina_mes.html"))
    assert [(e.id, e.data, e.numero) for e in eds] == [
        ("q9jMzVWy", date(2014, 3, 31), "903"), ("wXjvAae8", date(2014, 3, 28), "902"),
        ("x7NQWjEW", date(2014, 3, 27), "901")]
    assert eds[0].titulo == "Edição 903 | Ano 4" and eds[0].url.endswith("/diarios/previsualizar/q9jMzVWy")
    assert own.petrolina_pdf_url(fix("petrolina_previa.html")) == (
        "https://doem.org.br/pe/petrolina/arquivos/download/50eb3375198464898aa849977aa94530/"
        "04f6c2408521221b6eb8adb600ab0bad.PDF")
    with pytest.raises(dompe.UnexpectedFormat):
        own.petrolina_month("<html></html>")
    with pytest.raises(dompe.UnexpectedFormat):
        own.petrolina_pdf_url("<html></html>")


def test_editions_of_caruaru_and_petrolina():
    def answer(url, method):
        if "caruaru" in url:
            return 200, fix("caruaru_home.html")
        if url.endswith("/diarios/2014/3"):
            return 200, fix("petrolina_mes.html")
        if "/diarios/2014/" in url:
            return 200, "<html>Petrolina diarios</html>"
        if "previsualizar" in url:
            return 200, fix("petrolina_previa.html")
        assert url.endswith("04f6c2408521221b6eb8adb600ab0bad.PDF")
        return 200, b"%PDF-1.4"

    c = fake_client(answer)
    assert [e.numero for e in c.editions("caruaru", "2026-12-16", "2026-12-18")] == ["2710", "2709"]
    pet = c.edicoes("petrolina", "2014-02-10", "2014-04-02")
    assert [e.numero for e in pet] == ["903", "902", "901"]
    assert [u.rsplit("/", 1)[-1] for m, u in c.calls if "/diarios/20" in u] == ["4", "3"]  # nothing before 03/2014
    assert c.url_do_pdf(pet[0]).endswith(".PDF") and c.pdf(pet[0]) == b"%PDF-1.4"


def test_santa_cruz_do_capibaribe():
    eds = own.scc_list(fix("scc_lista.html"))
    assert len(eds) == 10 and eds[0].id == "7025" and eds[0].data == date(2026, 12, 17)
    assert eds[0].titulo == "gabinete do prefeito - decreto municipal nº 092/2026"
    assert eds[0].url == "https://santacruzdocapibaribe.pe.gov.br/artigos/diariooficial/id/7025"
    assert own.scc_list(fix("scc_lista_vazia.html")) == []
    assert own._long_date("20 de Março de 2020") == date(2020, 3, 20)
    assert own._long_date("21 de February de 2020") == date(2020, 2, 21)
    part, files = own.scc_act(fix("scc_ato.html"))
    assert part.parte == eds[0].titulo and part.texto.startswith("DECRETO Nº 092/2026, DE 17 DE DEZEMBRO DE 2026.")
    assert part.texto.endswith("PREFEITO DO MUNICÍPIO DE SANTA CRUZ DO CAPIBARIBE/PE") and len(part.texto) == 1926
    assert files == ["https://santacruzdocapibaribe.pe.gov.br/public/files/file_6b254a49529b07.33094167_1797605961.pdf"]
    for bad in (own.scc_list, own.scc_act):
        with pytest.raises(dompe.UnexpectedFormat):
            bad("<html></html>")
    with pytest.raises(dompe.UnexpectedFormat):
        own._long_date("17 de Dezembruary de 2026")


def _scc_site(acts=395):
    """A list like the site's: act k (0 = newest) is dated k // 3 days before 2026-12-17."""
    from datetime import timedelta
    months = "January February March April May June July August September October November December".split()

    def day(k):
        return date(2026, 12, 17) - timedelta(days=k // 3)

    def answer(url, method):
        if "/id/" in url:
            return 200, fix("scc_ato.html")
        n = int(url.rsplit("/", 1)[-1])
        items = "".join(
            f'<a href="/artigos/diariooficial/id/{acts - k}"><p class="subtitle text-justify">ato {acts - k}</p>'
            f'<p class="data">{day(k).day:02d} de {months[day(k).month - 1]} de {day(k).year}</p></a>'
            for k in range((n - 1) * 10, min(n * 10, acts)))
        return 200, f'<div id="conteudo">{items}<ul class="pagination"></ul></div>'

    return answer, day


def test_editions_of_santa_cruz_do_capibaribe_reach_an_old_period_in_few_requests():
    answer, day = _scc_site()
    c = fake_client(answer)
    got = c.editions("santa-cruz-do-capibaribe", "2026-09-01", "2026-09-10")
    assert [e.id for e in got] == [str(395 - k) for k in range(395) if date(2026, 9, 1) <= day(k) <= date(2026, 9, 10)]
    assert len(got) == 30 and len(c.calls) <= 15
    c = fake_client(answer)
    assert len(c.editions("santa-cruz-do-capibaribe", "2026-12-16", "2026-12-31")) == 6 and len(c.calls) == 1
    c = fake_client(answer)
    assert len(c.edicoes("santa-cruz-do-capibaribe", "2020-01-01", "2026-08-08")) == 2 and len(c.calls) <= 15
    assert c.editions("santa-cruz-do-capibaribe", "2019-01-01", "2019-12-31") == []
    assert c.edition_text(got[0])[0].texto.startswith("DECRETO Nº 092/2026")
    assert c.pdf_url(got[0]).endswith("_1797605961.pdf")


def test_editions_of_each_source(monkeypatch):
    def answer(url, method):
        if "edicoes?ano=" in url:
            return 200, fix("recife_ano.json")
        if url.endswith("/texto"):
            return 200, fix("recife_texto.json")
        if "page=1" in url:
            return 200, fix("jaboatao_lista.html")
        if "page=" in url:
            return 200, fix("jaboatao_lista_vazia.html")
        if "camaragibe" in url:
            return (200, b"%PDF-1.7") if "2026-12-17" in url else (404, "")
        if "jaboatao" in url:
            return 200, fix("jaboatao_edicao.html")
        return 200, b"%PDF-1.7 ..."

    c = fake_client(answer)
    rec = c.editions("recife", "2026-12-16", "2026-12-18")
    assert [e.data for e in rec] == [date(2026, 12, 17)]
    jab = c.edicoes("jaboatao", "2026-12-16", "2026-12-18")
    assert [e.numero for e in jab] == ["237", "236"]
    assert c.edition_text(jab[0])[0].texto.startswith("DECRETO Nº 371")
    cam = c.editions("camaragibe", "2026-12-16", "2026-12-18")
    assert [e.id for e in cam] == ["2026-12-17"] and [m for m, u in c.calls if "camaragibe" in u] == ["HEAD"] * 3
    antiga = own.recife_editions(json.loads(fix("recife_ano.json")))[0]
    texto = dompe.Edition(**{**antiga.as_dict(), "data": antiga.data, "formato": "TEXTO"})
    assert c.texto_da_edicao(texto)[0].parte == "Poder Executivo — Decretos"
    monkeypatch.setattr("dompe.client.pdf_pages", lambda pdf: [("p. 1", "Decreto")])
    assert c.edition_text(rec[0]) == [dompe.Part("p. 1", "Decreto")]
    assert c.pdf(cam[0]).startswith(b"%PDF")
    with pytest.raises(dompe.DompeError):
        c.pdf(jab[0])
    with pytest.raises(ValueError):
        c.editions("olinda", "2026-12-01")


# ---------- transport

def test_403_is_not_retried_5xx_is_and_429_waits():
    c = fake_client(lambda u, m: (403, ""))
    with pytest.raises(dompe.Blocked):
        c.item("AA")
    assert len(c.calls) == 1
    answers = iter([(503, ""), (200, fix("amupe_materia.html"))])
    c = fake_client(lambda u, m: next(answers))
    assert c.item("28B0EDEC").codigo == "28B0EDEC" and len(c.calls) == 2
    c = fake_client(lambda u, m: (429, ""))
    with pytest.raises(dompe.RateLimited) as e:
        c.item("AA")
    assert e.value.retry_after == 60 and c.sleeps == [120, 300, 600] and len(c.calls) == 4
    with pytest.raises(dompe.NotFound):
        fake_client(lambda u, m: (404, "")).item("AA")


def test_addresses_taken_from_a_page_stay_on_the_site_and_only_http_is_requested():
    c = fake_client(lambda u, m: (200, b"%PDF"))
    for bad in ("file:///etc/passwd", "ftp://x/y.pdf", "/etc/passwd", "javascript:alert(1)"):
        with pytest.raises(dompe.DompeError):
            c.pdf(bad)
    assert c.calls == []
    with pytest.raises(dompe.UnexpectedFormat):
        own.petrolina_pdf_url('<object data="https://doem.org.br/pdf.js/web/viewer.html?file=http%3A%2F%2F169.254.169.254%2Fx.pdf">')
    act = ('<div class="description">x</div><a href="http://127.0.0.1/a.pdf" class="btn btn-arquivo">a</a>'
           '<a href="/public/files/b.pdf" class="btn btn-arquivo">b</a>')
    assert own.scc_act(act)[1] == ["https://santacruzdocapibaribe.pe.gov.br/public/files/b.pdf"]


def test_amupe_is_never_asked_faster_than_every_3_s():
    assert dompe.Client(interval=1.5).http.intervals[amupe.HOST] == 3.0
    clock = [0.0]
    sleeps = []
    h = Http(interval=1.0, intervals={"a": 3.0}, _fetch=lambda *a: Response(200, b""),
             _sleep=lambda s: (sleeps.append(s), clock.__setitem__(0, clock[0] + s)), _clock=lambda: clock[0])
    h.get("http://a/1"); h.get("http://a/2"); h.get("http://b/1"); h.get("http://b/2")
    assert sleeps == [3.0, 1.0]
