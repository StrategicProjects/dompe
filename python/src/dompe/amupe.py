"""Parsers for the AMUPE gazette (SIGPub platform): search result pages and act pages."""

from __future__ import annotations

import html
import re
from datetime import date

from .http import UnexpectedFormat
from .models import Item, ItemText
from .text import html_to_text

BASE = "https://www.diariomunicipal.com.br/amupe"
HOST = "www.diariomunicipal.com.br"
PER_PAGE = 25
CAP = 2000
FIRST_EDITION = date(2009, 11, 12)


def _clean(s: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def _br_date(s: str) -> date:
    d, m, y = s.strip().split("/")
    return date(int(y), int(m), int(d))


_RE_TOTAL = re.compile(r'busca-avancada__resumo">\s*Mostrando.*?de\s*<strong>([\d.]+)</strong>', re.S)
_RE_CARD = re.compile(r'<li class="materia-card">(.*?)</li>', re.S)
_RE_TITLE = re.compile(r'materia-card__titulo">\s*<a href="/amupe/materia/([0-9A-Fa-f]+)"[^>]*>(.*?)</a>', re.S)
_RE_BODY = re.compile(r'<div id="materia"[^>]*>(.*)</div>\s*<footer class="verificacao">', re.S)
_RE_SIGN = re.compile(r'<div align="right">\s*<br\s*/?>\s*<b>Publicado por:.*?</div>\s*$', re.S)


def _span(block: str, cls: str) -> str:
    m = re.search(rf'class="{cls}"[^>]*>(.*?)</span>', block, re.S)
    return _clean(m.group(1)) if m else ""


def _dd(block: str, label: str) -> str:
    m = re.search(rf"<dt>{label}</dt>\s*<dd[^>]*>(.*?)</dd>", block, re.S)
    return _clean(m.group(1)) if m else ""


def item_url(code: str) -> str:
    return f"{BASE}/materia/{code.upper()}"


def edition_pdf_url(code: str) -> str:
    return f"{BASE}/download/edicao/{code.upper()}"


def parse_list(page: str) -> tuple[int, list[Item]]:
    """Total announced by the page (2001 when over the cap) and the acts on it."""
    if 'id="busca_avancada_pagina"' not in page and "busca_avancada[pagina]" not in page:
        raise UnexpectedFormat("search page without the expected form")
    m = _RE_TOTAL.search(page)
    if not m:
        return 0, []
    total = int(m.group(1).replace(".", ""))
    items = []
    for block in _RE_CARD.findall(page):
        t = _RE_TITLE.search(block)
        when = _dd(block, "Circula[^<]*")
        if not t or not when:
            raise UnexpectedFormat("act card without title or circulation date")
        code = t.group(1).upper()
        items.append(Item(code, _clean(t.group(2)), _span(block, "materia-card__entidade"),
                          _span(block, "materia-card__orgao"), _br_date(when), _dd(block, "Edi[^<]*"), item_url(code)))
    if total and not items:
        raise UnexpectedFormat("the page announces results but no card was read")
    return total, items


def parse_item(page: str, code: str) -> ItemText:
    m = _RE_BODY.search(page)
    if not m:
        raise UnexpectedFormat(f"act {code}: body not found")
    body = m.group(1).strip()
    ent = re.search(r'class="documento__entidade">(.*?)</h1>', page, re.S)
    org = re.search(r'class="documento__orgao">(.*?)</p>', page, re.S)
    footer = page[m.end(1):]
    published = _dd(footer, "Publicada em")
    return ItemText(
        codigo=code.upper(),
        entidade=_clean(ent.group(1)) if ent else "",
        orgao=_clean(org.group(1)) if org else "",
        data=_br_date(published) if published else None,
        edicao=_dd(footer, "Edi[^<]*"),
        # the footer "Publicado por: ... / Código Identificador" is not part of the act
        texto=html_to_text(_RE_SIGN.sub("", body)),
        html=body,
        url=item_url(code),
    )


def search_params(entity: int | None, start: date, end: date, page: int, text: str, order: str):
    return [
        ("busca_avancada[texto]", text),
        ("busca_avancada[titulo]", ""),
        ("busca_avancada[entidade]", "" if entity is None else str(entity)),
        ("busca_avancada[orgao]", ""),
        ("busca_avancada[dataInicio]", start.isoformat()),
        ("busca_avancada[dataFim]", end.isoformat()),
        ("busca_avancada[ordenacao]", order),
        ("busca_avancada[pagina]", str(page)),
    ]


def parse_entities(page: str) -> list[tuple[int, str]]:
    m = re.search(r'<select[^>]*id="busca_avancada_entidade"[^>]*>(.*?)</select>', page, re.S)
    if not m:
        raise UnexpectedFormat("search form without the list of entities")
    found = re.findall(r'<option[^>]*value="(\d+)"[^>]*>(.*?)</option>', m.group(1), re.S)
    if len(found) < 50:
        raise UnexpectedFormat(f"list of entities too short ({len(found)})")
    return [(int(i), _clean(n)) for i, n in found]
