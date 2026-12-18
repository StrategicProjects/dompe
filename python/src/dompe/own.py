"""Parsers for the municipalities' own gazettes: Recife, Jaboatão, Camaragibe, Caruaru, Petrolina."""

from __future__ import annotations

import html
import json
import re
import urllib.parse
from datetime import date
from html.parser import HTMLParser

from .http import UnexpectedFormat
from .entities import OWN as OWN_ENTITIES  # noqa: F401
from .models import Edition, Part
from .text import BLOCK, CELL, SKIP, clean_lines, html_to_text

# ---------- Recife (public API of the gazette site)

RECIFE_API = "https://dome-backend.app.emprel.gov.br/api/publico"
RECIFE_SITE = "https://diariooficial.recife.pe.gov.br"
RECIFE_FIRST_YEAR = 2001


def recife_editions(data) -> list[Edition]:
    if not isinstance(data, list):
        raise UnexpectedFormat("recife: the list of editions is not a list")
    out = []
    for d in data:
        try:
            when = date.fromisoformat(d["data"])
            kind = d.get("tipo") or ""
            number = str(d["numero"]) + ("" if kind in ("", "ORDINARIA") else f" ({kind.lower()})")
            version = str(d.get("versao") or "")
            out.append(Edition(
                fonte="recife", id=str(int(d["id"])), data=when, numero=number, titulo=d.get("nome") or "",
                url=f"{RECIFE_SITE}/dia/{when.isoformat()}?edicao={int(d['id'])}", formato=d["formato"],
                url_pdf=f"{RECIFE_API}/edicoes/{int(d['id'])}/pdf" + (f"?v={version}" if version else ""),
                versao=version, paginas=int(d.get("paginas") or 0)))
        except (KeyError, TypeError, ValueError) as e:
            raise UnexpectedFormat(f"recife: edition without the expected field: {e}") from e
    return out


def recife_text(data) -> list[Part]:
    """Acts of a ``TEXTO`` edition."""
    if not isinstance(data, list):
        raise UnexpectedFormat("recife: the text of the edition is not a list")
    out = []
    for m in data:
        label = " — ".join(x for x in (m.get("secao"), m.get("titulo")) if x)
        body = "\n".join(x for x in (m.get("responsavel"), m.get("texto")) if x)
        if body.strip():
            out.append(Part(label, body))
    return out


# ---------- Jaboatão dos Guararapes (one HTML page per edition)

JABOATAO_SITE = "https://diariooficial.jaboatao.pe.gov.br"
_RE_LINK = re.compile(r'<a [^>]*href="(/(\d{4})/(\d{2})/(\d{2})/[^"]+)"[^>]*>(.*?)</a>', re.S)
_RE_ARTICLE = re.compile(r'<div class="[^"]*\barticle\b[^"]*">(.*)</main>', re.S)


def _plain(s: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def jaboatao_list(page: str) -> list[Edition]:
    if "<main" not in page:
        raise UnexpectedFormat("jaboatao: list page without the expected content")
    out, seen = [], set()
    for path, y, m, d, inner in _RE_LINK.findall(page):
        if path in seen:
            continue
        seen.add(path)
        t = re.search(r"<h2[^>]*>(.*?)</h2>", inner, re.S)
        title = _plain(t.group(1)) if t else ""
        n = re.search(r"N[ºo°.]?\s*(\d+)", title, re.I)
        out.append(Edition(fonte="jaboatao", id=path, data=date(int(y), int(m), int(d)),
                           numero=n.group(1) if n else "", titulo=title, url=JABOATAO_SITE + path, formato="HTML"))
    return out


class _JaboataoEdition(HTMLParser):
    """Splits the text by publication, keeping each one's department and kind."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[Part] = []
        self._buf: list[str] = []
        self._divs: list[str] = []
        self._dept = self._kind = ""
        self._mute = 0

    def flush(self) -> None:
        text = clean_lines("".join(self._buf))
        self._buf = []
        label = " — ".join(x for x in (self._dept, self._kind) if x)
        if text and text.lower() != self._dept.lower():  # the department heading alone is not a part
            self.parts.append(Part(label, text))

    def handle_starttag(self, tag, attrs):
        if tag in SKIP:
            self._mute += 1
            return
        if tag == "div":
            a = dict(attrs)
            classes = (a.get("class") or "").split()
            mark = next((c for c in ("secretaria", "tipoPublicacao", "publicacao") if c in classes), "")
            if mark:
                self.flush()
                if mark == "secretaria":
                    self._dept, self._kind = (a.get("data-name") or "").strip(), ""
                elif mark == "tipoPublicacao":
                    self._kind = (a.get("data-name") or "").strip()
            self._divs.append(mark)
        if tag in BLOCK:
            self._buf.append("\n")

    def handle_endtag(self, tag):
        if tag in SKIP:
            self._mute = max(0, self._mute - 1)
            return
        if tag == "div" and self._divs:
            mark = self._divs.pop()
            if mark:
                self.flush()
            if mark == "secretaria":
                self._dept = self._kind = ""
            elif mark == "tipoPublicacao":
                self._kind = ""
        if tag in CELL:
            self._buf.append(" | ")
        elif tag in BLOCK:
            self._buf.append("\n")

    def handle_data(self, data):
        if not self._mute:
            self._buf.append(data)


def jaboatao_text(page: str) -> list[Part]:
    m = _RE_ARTICLE.search(page)
    if not m:
        raise UnexpectedFormat("jaboatao: edition page without the text block")
    reader = _JaboataoEdition()
    reader.feed(m.group(1))
    reader.close()
    reader.flush()
    return reader.parts


# ---------- Camaragibe (e-DOM: one PDF per day at a predictable address)

CAMARAGIBE_SITE = "https://diariooficial.camaragibe.pe.gov.br"
CAMARAGIBE_FIRST_DAY = date(2020, 12, 17)


def camaragibe_edition(day: date) -> Edition:
    url = f"{CAMARAGIBE_SITE}/storage/edicao/edicao{day.isoformat()}.pdf"
    return Edition(fonte="camaragibe", id=day.isoformat(), data=day, numero="",
                   titulo=f"e-DOM — Camaragibe, {day:%d/%m/%Y}", url=url, formato="PDF", url_pdf=url)


# ---------- Caruaru (the whole archive comes as JSON inside the home page)

CARUARU_SITE = "https://diariooficial.caruaru.pe.gov.br"
_RE_CARUARU = re.compile(r"""id="diariosJSON"\s+data-items=(['"])(.*?)\1""", re.S)


def caruaru_editions(page: str) -> list[Edition]:
    """Every edition of the archive, most recent first. Who published each one is not kept."""
    m = _RE_CARUARU.search(page)
    if not m:
        raise UnexpectedFormat("caruaru: page without the list of editions")
    try:
        data = json.loads(html.unescape(m.group(2)))
        out = []
        for d in data:
            f = d["arquivo"]
            when = date.fromisoformat(d["dataEntrada"])
            n = re.search(r"(\d+)", f["nome"])
            out.append(Edition(
                fonte="caruaru", id=str(int(f["id"])), data=when, numero=str(int(n.group(1))) if n else "",
                titulo=f["nome"], url=f"{CARUARU_SITE}/consultar?tipo=1&data={when.isoformat()}",
                formato=f["name"].rsplit(".", 1)[-1].upper(), url_pdf=f"{CARUARU_SITE}/download/{int(f['id'])}"))
    except (KeyError, TypeError, ValueError) as e:
        raise UnexpectedFormat(f"caruaru: edition without the expected field: {e}") from e
    return sorted(out, key=lambda e: (e.data, int(e.id)), reverse=True)


# ---------- Petrolina (DOEM platform: one page per month, the PDF behind a preview page)

PETROLINA_SITE = "https://doem.org.br/pe/petrolina"
PETROLINA_FIRST_MONTH = date(2014, 3, 1)
_RE_PETROLINA = re.compile(
    r'<div class="box-diario" id="diario-([A-Za-z0-9_-]+?)(\d{4})(\d{2})(\d{2})">\s*<h2>(.*?)<span', re.S)
_RE_PETROLINA_PDF = re.compile(r"""viewer\.html\?file=([^&"']+)""")


def petrolina_month(page: str) -> list[Edition]:
    if "Petrolina" not in page or "diarios" not in page:
        raise UnexpectedFormat("petrolina: month page without the expected content")
    out = []
    for key, y, m, d, title in _RE_PETROLINA.findall(page):
        title = _plain(title)
        n = re.search(r"Edi\S+\s+([\d.]+)", title)
        out.append(Edition(fonte="petrolina", id=key, data=date(int(y), int(m), int(d)),
                           numero=n.group(1).replace(".", "") if n else "", titulo=title,
                           url=f"{PETROLINA_SITE}/diarios/previsualizar/{key}", formato="PDF"))
    if not out and "box-diario" in page:
        raise UnexpectedFormat("petrolina: the page has editions but none was read")
    return out


def petrolina_pdf_url(page: str) -> str:
    """Address of the PDF, from the preview page of an edition."""
    m = _RE_PETROLINA_PDF.search(page)
    if not m:
        raise UnexpectedFormat("petrolina: preview page without the address of the PDF")
    url = urllib.parse.unquote(html.unescape(m.group(1)))
    # the address comes from the page: only the site's own files are accepted
    if not url.startswith(PETROLINA_SITE.rsplit("/", 2)[0] + "/"):
        raise UnexpectedFormat(f"petrolina: the PDF is at an unexpected address: {url}")
    return url


# ---------- Santa Cruz do Capibaribe (no editions: one page per act, listed 10 at a time)

SCC = "santa-cruz-do-capibaribe"
SCC_SITE = "https://santacruzdocapibaribe.pe.gov.br"
_MONTHS = {m: i % 12 + 1 for i, m in enumerate(
    "janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro "
    "january february march april may june july august september october november december".split())}
_RE_SCC = re.compile(
    r'<a href="/artigos/diariooficial/id/(\d+)">\s*<p class="subtitle[^"]*">(.*?)</p>\s*<p class="data">(.*?)</p>', re.S)
_RE_SCC_FILE = re.compile(r'<a [^>]*href="([^"]+)"[^>]*class="[^"]*\bbtn-arquivo\b')


def _long_date(s: str) -> date:
    """"17 de December de 2026" or "20 de Março de 2020": the site mixes the two languages."""
    m = re.match(r"\s*(\d{1,2})\s+de\s+(\S+)\s+de\s+(\d{4})\s*$", s)
    if not m or m.group(2).lower() not in _MONTHS:
        raise UnexpectedFormat(f"unrecognised date: {s!r}")
    return date(int(m.group(3)), _MONTHS[m.group(2).lower()], int(m.group(1)))


def scc_list(page: str) -> list[Edition]:
    """Acts of one page of the list, each as an edition of a single act. Empty past the last page."""
    if 'class="pagination"' not in page:
        raise UnexpectedFormat("santa cruz do capibaribe: list page without the expected content")
    out = [Edition(fonte=SCC, id=i, data=_long_date(_plain(when)), numero="", titulo=_plain(title),
                   url=f"{SCC_SITE}/artigos/diariooficial/id/{i}", formato="HTML")
           for i, title, when in _RE_SCC.findall(page)]
    if not out and "/artigos/diariooficial/id/" in page:
        raise UnexpectedFormat("santa cruz do capibaribe: the page has acts but none was read")
    return out


def _div_body(page: str, start: int) -> str:
    """Inner HTML of the div whose opening tag ends at ``start``."""
    depth = 1
    for m in re.compile(r"<(/?)div\b", re.I).finditer(page, start):
        depth += -1 if m.group(1) else 1
        if depth == 0:
            return page[start:m.start()]
    raise UnexpectedFormat("santa cruz do capibaribe: text block not closed")


def scc_act(page: str) -> tuple[Part, list[str]]:
    """The text of an act and the addresses of its attached files."""
    m = re.search(r'<div class="description[^"]*">', page)
    if not m:
        raise UnexpectedFormat("santa cruz do capibaribe: act page without the text block")
    title = re.search(r'<p [^>]*class="subtitle"[^>]*>(.*?)</p>', page, re.S)
    files = [urllib.parse.urljoin(SCC_SITE, html.unescape(f)) for f in _RE_SCC_FILE.findall(page)]
    files = [f for f in files if f.startswith(SCC_SITE + "/")]  # only the site's own files
    return Part(_plain(title.group(1)) if title else "", html_to_text(_div_body(page, m.end()))), files
