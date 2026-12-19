"""Human readable notification texts (only used for ntfy-transport devices; UnifiedPush carries ids only)."""

from __future__ import annotations

TEXTS: dict[str, dict[str, str]] = {
    "document_added": {"en": "New document", "de": "Neues Dokument"},
    "document_inbox": {"en": "Document in inbox", "de": "Dokument im Posteingang"},
    "document_processed": {"en": "Document processed", "de": "Dokument verarbeitet"},
    "document_failed": {"en": "Document processing failed", "de": "Dokumentverarbeitung fehlgeschlagen"},
    "document_updated": {"en": "Document changed", "de": "Dokument geändert"},
    "document_deleted": {"en": "Document deleted", "de": "Dokument gelöscht"},
    "tag_added": {"en": "Tag added to a document", "de": "Tag zu Dokument hinzugefügt"},
    "tag_removed": {"en": "Tag removed from a document", "de": "Tag von Dokument entfernt"},
    "invoice_due": {"en": "Invoice due soon", "de": "Rechnung bald fällig"},
    "invoice_overdue": {"en": "Invoice overdue", "de": "Rechnung überfällig"},
    "contract_expiring": {"en": "Contract expiring", "de": "Vertrag läuft aus"},
    "notice_period": {"en": "Notice period", "de": "Kündigungsfrist"},
    "reminder": {"en": "Reminder", "de": "Erinnerung"},
    "inbox_stale": {"en": "Document waiting in inbox", "de": "Dokument wartet im Posteingang"},
    "server_unreachable": {"en": "Paperless-ngx is unreachable", "de": "Paperless-ngx ist nicht erreichbar"},
    "server_reachable": {
        "en": "Paperless-ngx is reachable again",
        "de": "Paperless-ngx ist wieder erreichbar",
    },
    "app_update": {"en": "Paperdeck update available", "de": "Paperdeck-Update verfügbar"},
    "push_server_error": {"en": "Push server error", "de": "Push-Server-Fehler"},
    "test": {"en": "Test notification", "de": "Testbenachrichtigung"},
}

HIDDEN = {"en": "New notification", "de": "Neue Benachrichtigung"}

NTFY_TAGS = {
    "document_added": "page_facing_up",
    "document_inbox": "inbox_tray",
    "document_processed": "white_check_mark",
    "document_failed": "x",
    "document_updated": "pencil2",
    "document_deleted": "wastebasket",
    "tag_added": "label",
    "tag_removed": "label",
    "invoice_due": "money_with_wings",
    "invoice_overdue": "rotating_light",
    "contract_expiring": "hourglass_flowing_sand",
    "notice_period": "calendar",
    "reminder": "alarm_clock",
    "inbox_stale": "inbox_tray",
    "server_unreachable": "warning",
    "server_reachable": "white_check_mark",
    "app_update": "arrow_up",
    "push_server_error": "warning",
    "test": "bell",
}


def event_text(event_type: str, locale: str, title: str | None = None) -> str:
    lang = "de" if locale.startswith("de") else "en"
    base = TEXTS.get(event_type, {}).get(lang) or TEXTS["reminder"][lang]
    return f"{base}: {title}" if title else base
