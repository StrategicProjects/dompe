"""HTML to plain text (one paragraph per line) and text of PDF pages."""

from __future__ import annotations

import re
import shutil
import subprocess
import tempfile
from html.parser import HTMLParser

from .http import MissingTool, UnexpectedFormat

BLOCK = {
    "p", "div", "br", "tr", "li", "ul", "ol", "table", "h1", "h2", "h3", "h4", "h5", "h6",
    "section", "article", "header", "footer", "blockquote", "pre", "hr", "dt", "dd",
}
CELL = {"td", "th"}
SKIP = {"script", "style"}


def clean_lines(raw: str) -> str:
    lines = []
    for line in raw.replace("\xa0", " ").split("\n"):
        line = re.sub(r"(\s*\|)+$", "", re.sub(r"\s+", " ", line).strip()).strip()
        if line:
            lines.append(line)
    return "\n".join(lines)


class _Reader(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self._mute = 0

    def handle_starttag(self, tag, attrs):
        if tag in SKIP:
            self._mute += 1
        elif tag in BLOCK:
            self.parts.append("\n")

    def handle_endtag(self, tag):
        if tag in SKIP:
            self._mute = max(0, self._mute - 1)
        elif tag in CELL:
            self.parts.append(" | ")
        elif tag in BLOCK:
            self.parts.append("\n")

    def handle_data(self, data):
        if not self._mute:
            self.parts.append(data)


def html_to_text(html: str) -> str:
    reader = _Reader()
    reader.feed(html)
    reader.close()
    return clean_lines("".join(reader.parts))


def pdf_pages(pdf: bytes) -> list[tuple[str, str]]:
    """Pairs ("p. N", text), one per page with text. Needs ``pdftotext`` (poppler)."""
    if not shutil.which("pdftotext"):
        raise MissingTool("pdftotext not found (install poppler)")
    with tempfile.NamedTemporaryFile(suffix=".pdf") as f:
        f.write(pdf)
        f.flush()
        r = subprocess.run(["pdftotext", "-enc", "UTF-8", f.name, "-"], capture_output=True, timeout=600)
    if r.returncode != 0:
        raise UnexpectedFormat(f"pdftotext failed: {r.stderr.decode(errors='replace')[:200]}")
    pages = r.stdout.decode("utf-8", errors="replace").split("\f")
    return [(f"p. {n}", t.strip()) for n, t in enumerate(pages, 1) if t.strip()]
