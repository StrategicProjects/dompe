"""Records returned by the client. Field names follow the sources and stay in Portuguese."""

from __future__ import annotations

from dataclasses import asdict, dataclass
from datetime import date


class _Record:
    def as_dict(self) -> dict:
        d = asdict(self)
        for k, v in d.items():
            if isinstance(v, date):
                d[k] = v.isoformat()
        return d


@dataclass(frozen=True)
class Item(_Record):
    """One act ("matéria") of the AMUPE gazette, as listed by the site search."""

    codigo: str
    titulo: str
    entidade: str
    orgao: str
    data: date
    edicao: str
    url: str


@dataclass(frozen=True)
class ItemText(_Record):
    """The full text of one AMUPE act."""

    codigo: str
    entidade: str
    orgao: str
    data: date | None
    edicao: str
    texto: str
    html: str
    url: str


@dataclass(frozen=True)
class Edition(_Record):
    """One edition of a municipality's own gazette."""

    fonte: str
    id: str
    data: date
    numero: str
    titulo: str
    url: str
    formato: str  # "TEXTO", "HTML" or "PDF"
    url_pdf: str = ""
    versao: str = ""
    paginas: int = 0


@dataclass(frozen=True)
class Part(_Record):
    """A piece of an edition: one act, or one page of a PDF."""

    parte: str
    texto: str
