"""The client: AMUPE acts (list, text, search) and editions of the municipalities' own gazettes."""

from __future__ import annotations

import json
import logging
from datetime import date, datetime, timedelta
from pathlib import Path

from . import amupe, own
from .entities import Entity, catalog, find_entity, read_tsv
from .http import DompeError, Http, NotFound, UnexpectedFormat
from .models import Edition, Item, ItemText, Part
from .text import pdf_pages

log = logging.getLogger("dompe")

OWN_SOURCES = ("recife", "jaboatao", "camaragibe", "caruaru", "petrolina", own.SCC)


def as_date(x) -> date:
    """Accepts ``date``, ``datetime``, "YYYY-MM-DD" and "DD/MM/YYYY"."""
    if isinstance(x, datetime):
        return x.date()
    if isinstance(x, date):
        return x
    s = str(x).strip()
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y"):
        try:
            return datetime.strptime(s, fmt).date()
        except ValueError:
            pass
    raise ValueError(f"unrecognised date: {x!r} (use YYYY-MM-DD or DD/MM/YYYY)")


class Client:
    """Unofficial client for the municipal official gazettes of Pernambuco.

    ``interval`` is the pause between requests to the same site, in seconds; the
    AMUPE site is never asked faster than once every 3 s. On a 429 the client waits
    (``waits_429``) and goes on; a 403 raises :class:`Blocked` and is not retried.
    """

    def __init__(self, interval: float = 1.5, retries: int = 3, timeout: float = 60,
                 waits_429: tuple[float, ...] = (120, 300, 600), user_agent: str | None = None,
                 _fetch=None, _sleep=None):
        kw = {}
        if user_agent:
            kw["user_agent"] = user_agent
        if _fetch:
            kw["_fetch"] = _fetch
        if _sleep:
            kw["_sleep"] = _sleep
        self.http = Http(interval, retries, timeout, waits_429, {amupe.HOST: 3.0}, **kw)

    # ---------- entities

    def entities(self, refresh: bool = False) -> list[Entity]:
        """The catalogue shipped with the package; ``refresh=True`` reads AMUPE's list from the site."""
        if not refresh:
            return catalog()
        found = amupe.parse_entities(self.http.get(f"{amupe.BASE}/pesquisar").text())
        fresh = read_tsv("".join(f"{i}\t{n}\n" for i, n in found))
        return sorted([*fresh, *own.OWN_ENTITIES], key=lambda e: (e.sigla, e.fonte))

    def _amupe_id(self, entity) -> int:
        if isinstance(entity, int):
            return entity
        found = find_entity(entity, source="amupe")
        return found[0].id  # type: ignore[return-value]

    # ---------- AMUPE acts

    def _page(self, entity, start, end, page, text, order) -> tuple[int, list[Item]]:
        r = self.http.get(f"{amupe.BASE}/pesquisar", amupe.search_params(entity, start, end, page, text, order))
        return amupe.parse_list(r.text())

    def _all(self, entity: int, start: date, end: date, text: str):
        total, items = self._page(entity, start, end, 1, text, "antiga")
        if total > amupe.CAP:
            if start >= end:
                raise UnexpectedFormat(f"more than {amupe.CAP} acts in a single day ({start})")
            mid = start + timedelta(days=(end - start).days // 2)
            yield from self._all(entity, start, mid, text)
            yield from self._all(entity, mid + timedelta(days=1), end, text)
            return
        yield from items
        for p in range(2, -(-total // amupe.PER_PAGE) + 1):
            yield from self._page(entity, start, end, p, text, "antiga")[1]

    def items(self, entity, start, end=None, text: str = "") -> list[Item]:
        """All acts an entity published in AMUPE's gazette in a period (metadata, no text).

        ``entity``: slug, name or AMUPE id. One request per 25 acts; a period with
        more than 2,000 acts is split, because the site shows at most that many.
        """
        start, end = as_date(start), as_date(end or date.today())
        seen, out = set(), []
        for it in self._all(self._amupe_id(entity), start, end, text):
            if it.codigo not in seen:
                seen.add(it.codigo)
                out.append(it)
        return out

    def item(self, code: str) -> ItemText:
        """Full text of one AMUPE act, by its 8-character identifier."""
        return amupe.parse_item(self.http.get(amupe.item_url(code)).text(), code)

    def search(self, text: str, entity=None, start=None, end=None, limit: int = 100,
               order: str = "recente") -> list[Item]:
        """The site's own word search (accepts a phrase in quotes). Up to ``limit`` acts.

        Without ``start`` the last 365 days are searched. ``order``: "recente",
        "antiga" or "relevancia".
        """
        if not text.strip():
            raise ValueError("search needs a text; use items() to list an entity")
        if order not in ("recente", "antiga", "relevancia"):
            raise ValueError("order must be 'recente', 'antiga' or 'relevancia'")
        end = as_date(end or date.today())
        start = as_date(start) if start else end - timedelta(days=365)
        ent = None if entity is None else self._amupe_id(entity)
        out: list[Item] = []
        page = 1
        while len(out) < limit:
            total, items = self._page(ent, start, end, page, text, order)
            out += items
            if not items or page * amupe.PER_PAGE >= min(total, amupe.CAP):
                break
            page += 1
        return out[:limit]

    def edition_pdf_url(self, code: str) -> str:
        """Address of the PDF of the whole state edition in which an AMUPE act came out."""
        return amupe.edition_pdf_url(code)

    # ---------- own gazettes

    def editions(self, source: str, start, end=None) -> list[Edition]:
        """Editions of a municipality's own gazette in a period, most recent first.

        ``source``: "recife", "jaboatao", "camaragibe", "caruaru", "petrolina" or
        "santa-cruz-do-capibaribe" (which has no editions: each act comes as one).
        Cost in requests: Recife one per year, Jaboatão one per 12 editions,
        Camaragibe one per day (the site has no list), Caruaru a single one (about
        1 MB, the whole archive), Petrolina one per month and Santa Cruz do
        Capibaribe one per 10 acts, plus up to about 20 to reach an old period.
        """
        start, end = as_date(start), as_date(end or date.today())
        if source == "recife":
            out = []
            for year in range(end.year, max(start.year, own.RECIFE_FIRST_YEAR) - 1, -1):
                data = json.loads(self.http.get(f"{own.RECIFE_API}/edicoes", {"ano": str(year)}).text())
                out += [e for e in own.recife_editions(data) if start <= e.data <= end]
            return sorted(out, key=lambda e: e.data, reverse=True)
        if source == "jaboatao":
            out, page = [], 1
            while True:
                eds = own.jaboatao_list(self.http.get(f"{own.JABOATAO_SITE}/", {"page": str(page)}).text())
                out += [e for e in eds if start <= e.data <= end]
                if not eds or min(e.data for e in eds) < start:
                    return out
                page += 1
        if source == "camaragibe":
            out, day = [], end
            while day >= max(start, own.CAMARAGIBE_FIRST_DAY):
                ed = own.camaragibe_edition(day)
                try:
                    self.http.get(ed.url, method="HEAD")
                    out.append(ed)
                except NotFound:
                    pass
                day -= timedelta(days=1)
            return out
        if source == "caruaru":
            eds = own.caruaru_editions(self.http.get(f"{own.CARUARU_SITE}/").text())
            return [e for e in eds if start <= e.data <= end]
        if source == "petrolina":
            out, month = [], end.replace(day=1)
            while month >= max(start.replace(day=1), own.PETROLINA_FIRST_MONTH):
                page = self.http.get(f"{own.PETROLINA_SITE}/diarios/{month.year}/{month.month}").text()
                out += [e for e in own.petrolina_month(page) if start <= e.data <= end]
                month = (month - timedelta(days=1)).replace(day=1)
            return sorted(out, key=lambda e: (e.data, int(e.numero or 0)), reverse=True)
        if source == own.SCC:
            return self._scc(start, end)
        raise ValueError(f"unknown source: {source!r} (use one of {', '.join(OWN_SOURCES)})")

    def _scc(self, start: date, end: date) -> list[Edition]:
        """The list runs from the newest act to the oldest, 10 per page, and has no
        filter by date: find the first page that reaches the period, then walk."""
        pages: dict[int, list[Edition]] = {}

        def page(n: int) -> list[Edition]:
            if n not in pages:
                url = f"{own.SCC_SITE}/artigos/diariooficial/pagina/{n}"
                pages[n] = own.scc_list(self.http.get(url).text())
            return pages[n]

        def newer(n: int) -> bool:  # every act of the page is after the period
            return bool(page(n)) and min(e.data for e in page(n)) > end

        lo, hi = 0, 1
        while newer(hi):
            lo, hi = hi, hi * 2
        while hi - lo > 1:
            mid = (lo + hi) // 2
            lo, hi = (mid, hi) if newer(mid) else (lo, mid)
        found: dict[str, Edition] = {}
        while page(hi):
            found.update((e.id, e) for e in page(hi) if start <= e.data <= end)
            if min(e.data for e in page(hi)) < start:  # the pages after this one are older still
                break
            hi += 1
        return sorted(found.values(), key=lambda e: (e.data, int(e.id)), reverse=True)

    def edition_text(self, edition: Edition) -> list[Part]:
        """Text of an edition, in parts: one per act when the source gives acts, one per page for a PDF.

        PDF editions need ``pdftotext`` (poppler) on the machine.
        """
        if edition.fonte == "recife" and edition.formato == "TEXTO":
            data = json.loads(self.http.get(f"{own.RECIFE_API}/edicoes/{edition.id}/texto").text())
            return own.recife_text(data)
        if edition.fonte == "jaboatao":
            return own.jaboatao_text(self.http.get(edition.url).text())
        if edition.fonte == own.SCC:
            return [own.scc_act(self.http.get(edition.url).text())[0]]
        return [Part(p, t) for p, t in pdf_pages(self.pdf(edition))]

    def pdf_url(self, edition: Edition) -> str:
        """Address of the PDF of an edition ("" when it has none).

        Petrolina costs one request: the address is on the preview page of the edition.
        So does Santa Cruz do Capibaribe, where it is the first file attached to the act.
        """
        if edition.fonte == own.SCC:
            files = own.scc_act(self.http.get(edition.url).text())[1]
            return files[0] if files else ""
        if edition.fonte == "petrolina" and not edition.url_pdf:
            return own.petrolina_pdf_url(self.http.get(edition.url).text())
        return edition.url_pdf

    def pdf(self, edition: Edition | str) -> bytes:
        """The PDF of an edition (or of any address), as bytes."""
        url = edition if isinstance(edition, str) else self.pdf_url(edition)
        if not url:
            raise DompeError("this edition has no PDF (it is published as HTML)")
        body = self.http.get(url).body
        if not body.startswith(b"%PDF"):
            raise UnexpectedFormat(f"{url}: the response is not a PDF")
        return body

    def download_pdf(self, edition: Edition | str, path) -> Path:
        path = Path(path)
        path.write_bytes(self.pdf(edition))
        return path

    # ---------- Portuguese aliases

    def entidades(self, atualizar: bool = False) -> list[Entity]:
        return self.entities(refresh=atualizar)

    def materias(self, entidade, inicio, fim=None, texto: str = "") -> list[Item]:
        return self.items(entidade, inicio, fim, texto)

    def materia(self, codigo: str) -> ItemText:
        return self.item(codigo)

    def buscar(self, texto: str, entidade=None, inicio=None, fim=None, limite: int = 100,
               ordem: str = "recente") -> list[Item]:
        return self.search(texto, entidade, inicio, fim, limite, ordem)

    def url_do_pdf_da_edicao(self, codigo: str) -> str:
        return self.edition_pdf_url(codigo)

    def edicoes(self, fonte: str, inicio, fim=None) -> list[Edition]:
        return self.editions(fonte, inicio, fim)

    def url_do_pdf(self, edicao: Edition) -> str:
        return self.pdf_url(edicao)

    def texto_da_edicao(self, edicao: Edition) -> list[Part]:
        return self.edition_text(edicao)

    def baixar_pdf(self, edicao: Edition | str, caminho) -> Path:
        return self.download_pdf(edicao, caminho)


Cliente = Client
