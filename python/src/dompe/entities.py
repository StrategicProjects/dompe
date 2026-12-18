"""Catalogue of entities (municipalities and consortia) and the source of each one.

Most publish in the gazette of AMUPE: ``entidades_amupe.tsv`` is the list of the
site's search form on 2026-12-18. Recife and Jaboatão dos Guararapes have their own
gazette and are not in AMUPE; Camaragibe has both.
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass
from importlib import resources


@dataclass(frozen=True)
class Entity:
    sigla: str
    nome: str
    fonte: str
    id: int | None = None


#: The 14 municipalities of the Recife Metropolitan Region (state Complementary Law
#: 382/2018, art. 1, as amended by Complementary Law 426/2020).
RMR = (
    "abreu-e-lima", "aracoiaba", "cabo-de-santo-agostinho", "camaragibe", "igarassu",
    "ilha-de-itamaraca", "ipojuca", "itapissuma", "jaboatao-dos-guararapes", "moreno",
    "olinda", "paulista", "recife", "sao-lourenco-da-mata",
)

OWN = (
    Entity("recife", "Recife", "recife"),
    Entity("jaboatao-dos-guararapes", "Jaboatão dos Guararapes", "jaboatao"),
    Entity("camaragibe", "Camaragibe (e-DOM)", "camaragibe"),
    Entity("caruaru", "Caruaru", "caruaru"),
    Entity("petrolina", "Petrolina", "petrolina"),
    Entity("santa-cruz-do-capibaribe", "Santa Cruz do Capibaribe (diário próprio)", "santa-cruz-do-capibaribe"),
)


def slug(name: str) -> str:
    """"Município da Ilha de Itamaracá" -> "ilha-de-itamaraca"; a consortium keeps its acronym."""
    n = name.strip()
    if " - " in n and not re.match(r"(?i)munic", n):
        n = n.rsplit(" - ", 1)[1]
    n = re.sub(r"(?i)^munic[ií]pio\s+(de|do|da|dos|das)\s+", "", n)
    n = "".join(c for c in unicodedata.normalize("NFD", n) if unicodedata.category(c) != "Mn").lower()
    return re.sub(r"[^a-z0-9]+", "-", n).strip("-")


def read_tsv(text: str) -> list[Entity]:
    out = []
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) == 2 and parts[0].strip().isdigit():
            out.append(Entity(slug(parts[1]), parts[1].strip(), "amupe", int(parts[0])))
    return out


def catalog() -> list[Entity]:
    text = resources.files("dompe").joinpath("entidades_amupe.tsv").read_text(encoding="utf-8")
    return sorted([*read_tsv(text), *OWN], key=lambda e: (e.sigla, e.fonte))


def find_entity(name, source: str | None = None, entities: list[Entity] | None = None) -> list[Entity]:
    """Entities (one per source) by slug, accent-free name or AMUPE id."""
    if isinstance(name, Entity):
        return [name]
    entities = entities if entities is not None else catalog()
    if source:
        entities = [e for e in entities if e.fonte == source]
    name = str(name)
    target = slug(name)
    exact = [e for e in entities if target == e.sigla or name.strip() == str(e.id)]
    if exact:
        return exact
    slugs = sorted({e.sigla for e in entities if target and target in e.sigla})
    if len(slugs) == 1:
        return [e for e in entities if e.sigla == slugs[0]]
    if slugs:
        raise KeyError(f"{name!r} is ambiguous: {', '.join(slugs)}")
    raise KeyError(f"unknown entity: {name!r} (see dompe.catalog())")
