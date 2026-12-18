"""dompe: unofficial client for the municipal official gazettes of Pernambuco, Brazil.

Every public name has a Portuguese alias: ``Cliente``, ``catalogo``, ``achar_entidade``.
"""

from .client import Client, Cliente, as_date
from .entities import RMR, Entity, catalog, find_entity
from .http import (Blocked, DompeError, MissingTool, NotFound, RateLimited, UnexpectedFormat, USER_AGENT)
from .models import Edition, Item, ItemText, Part
from .text import html_to_text, pdf_pages

__version__ = "0.1.0.dev0"

catalogo = catalog
achar_entidade = find_entity

__all__ = [
    "Client", "Cliente", "Entity", "Item", "ItemText", "Edition", "Part", "RMR",
    "catalog", "catalogo", "find_entity", "achar_entidade", "as_date", "html_to_text", "pdf_pages",
    "DompeError", "Blocked", "RateLimited", "NotFound", "UnexpectedFormat", "MissingTool",
    "USER_AGENT", "__version__",
]
