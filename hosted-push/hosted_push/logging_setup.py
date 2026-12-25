"""Logging with a redaction safety net.

The first line of defence is that no call site passes tokens, secrets, usernames or full ids to a logger.
The filter below only catches accidents (for example a third-party exception message).
"""

from __future__ import annotations

import logging
import re
import sys

_REDACTIONS = [
    (re.compile(r"(?i)\b(bearer|token)\s+[A-Za-z0-9._~+/=:-]{8,}"), r"\1 [redacted]"),
    (
        re.compile(r"(?i)((?:secret|password|token|user|username)[\"']?\s*[=:]\s*[\"']?)[^\s,;'\"&}]+"),
        r"\1[redacted]",
    ),
    (re.compile(r"\b([0-9a-f]{8})-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"), r"\1…"),
    (re.compile(r"[A-Za-z0-9_:-]{40,}"), "[redacted]"),
]


def sanitize(text: str, limit: int = 2000) -> str:
    for pattern, repl in _REDACTIONS:
        text = pattern.sub(repl, text)
    return text if len(text) <= limit else text[: limit - 1] + "…"


class RedactingFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        return sanitize(super().format(record), limit=4000)


def configure_logging(level: str = "INFO") -> None:
    handler = logging.StreamHandler(sys.stderr)  # stdout stays clean for CLI output
    handler.setFormatter(RedactingFormatter("%(asctime)s %(levelname)-7s %(name)s: %(message)s"))
    root = logging.getLogger()
    for existing in [h for h in root.handlers if getattr(h, "_hosted_push", False)]:
        root.removeHandler(existing)
    handler._hosted_push = True  # type: ignore[attr-defined]
    root.addHandler(handler)
    root.setLevel(level)
    for noisy in ("httpx", "httpcore", "alembic"):
        logging.getLogger(noisy).setLevel(logging.WARNING)
    # Access lines contain instance ids and possibly query parameters with user names.
    logging.getLogger("uvicorn.access").disabled = True


def short(identifier: str) -> str:
    return identifier[:8]
