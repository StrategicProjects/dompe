"""Paced requests: one rhythm per host, retries on transient failures, no retry on blocks.

Standard library only. The transport (``_fetch``) is replaceable in tests.
"""

from __future__ import annotations

import logging
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

log = logging.getLogger("dompe")

USER_AGENT = "dompe-python/0.1.0 (unofficial client; reads municipal official gazettes)"


class DompeError(Exception):
    """Base class of the package errors."""


class Blocked(DompeError):
    """The site refused the request (403). Never retried, never worked around."""


class RateLimited(DompeError):
    """The site asked to wait (429) and kept asking after the configured waits."""

    def __init__(self, msg: str, retry_after: float | None = None):
        super().__init__(msg)
        self.retry_after = retry_after


class NotFound(DompeError):
    """The address does not exist (404)."""


class UnexpectedFormat(DompeError):
    """The response does not have the expected structure: the site changed."""


class MissingTool(DompeError):
    """``pdftotext`` (poppler) is needed to read text from a PDF edition."""


@dataclass
class Response:
    status: int
    body: bytes
    headers: dict[str, str] = field(default_factory=dict)

    def text(self, encoding: str = "utf-8") -> str:
        return self.body.decode(encoding, errors="replace")


def _fetch_urllib(url: str, method: str, headers: dict[str, str], timeout: float) -> Response:
    req = urllib.request.Request(url, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return Response(r.status, r.read(), {k.lower(): v for k, v in r.headers.items()})
    except urllib.error.HTTPError as e:
        return Response(e.code, e.read() or b"", {k.lower(): v for k, v in e.headers.items()})


class Http:
    def __init__(self, interval: float = 1.5, retries: int = 3, timeout: float = 60,
                 waits_429: tuple[float, ...] = (120, 300, 600), intervals: dict[str, float] | None = None,
                 user_agent: str = USER_AGENT, _fetch=_fetch_urllib, _sleep=time.sleep, _clock=time.monotonic):
        self.interval = interval
        self.retries = retries
        self.timeout = timeout
        self.waits_429 = waits_429
        self.intervals = dict(intervals or {})
        self.user_agent = user_agent
        self._fetch = _fetch
        self._sleep = _sleep
        self._clock = _clock
        self._last: dict[str, float] = {}
        self.requests = 0
        self.waits = 0

    def _pace(self, host: str) -> None:
        before = self._last.get(host)
        if before is not None:
            left = max(self.interval, self.intervals.get(host, 0)) - (self._clock() - before)
            if left > 0:
                self._sleep(left)
        self._last[host] = self._clock()

    def get(self, url: str, params=None, method: str = "GET") -> Response:
        if params:
            url += ("&" if "?" in url else "?") + urllib.parse.urlencode(params)
        parts = urllib.parse.urlsplit(url)
        if parts.scheme not in ("http", "https") or not parts.netloc:
            raise DompeError(f"{url}: only http and https addresses are requested")
        host = parts.netloc
        headers = {"User-Agent": self.user_agent}
        waits = list(self.waits_429)
        last: Exception | None = None
        n = 0
        while n < self.retries:
            n += 1
            self._pace(host)
            self.requests += 1
            try:
                r = self._fetch(url, method, headers, self.timeout)
            except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as e:
                last = DompeError(f"{url}: {e}")
                self._sleep(5 * n)
                continue
            if r.status == 403:
                raise Blocked(f"{url}: 403")
            if r.status == 404:
                raise NotFound(f"{url}: 404")
            if r.status == 429:
                asked = r.headers.get("retry-after", "")
                asked = float(asked) if asked.isdigit() else None
                if not waits or (asked or 0) > 1800:
                    raise RateLimited(f"{url}: 429", asked)
                wait = max(waits.pop(0), asked or 0)
                log.info("%s asked to wait (429); sleeping %.0f s", host, wait)
                self.waits += 1
                self._sleep(wait)
                n -= 1
                continue
            if r.status >= 500:
                last = DompeError(f"{url}: {r.status}")
                self._sleep(5 * n)
                continue
            if r.status >= 400:
                raise DompeError(f"{url}: {r.status}")
            return r
        raise last or DompeError(url)
