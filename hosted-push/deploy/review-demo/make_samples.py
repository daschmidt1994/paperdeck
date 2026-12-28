"""Generate the fictitious sample documents for the review demo (needs reportlab). Usage: make_samples.py <out dir>.

Every company, person, address, IBAN and amount is invented; IBANs use the documented example ranges.
"""

import json
import sys
from pathlib import Path

from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas

OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

SENDER = "Max Mustermann · Beispielgasse 1 · 1010 Wien"

DOCS = [
    dict(
        file="stromrechnung-2026-11.pdf",
        title="Stromrechnung November 2026",
        correspondent="Musterstrom GmbH",
        type="Rechnung",
        tags=["Haushalt", "Bezahlt"],
        created="2026-11-28",
        lines=[
            "Rechnung Nr. MS-2026-11-4711",
            "Abrechnungszeitraum: 01.11.2026 – 30.11.2026",
            "Verbrauch: 245 kWh",
            "Gesamtbetrag: 78,40 EUR",
            "Wird per SEPA-Lastschrift eingezogen.",
        ],
    ),
    dict(
        file="internet-2026-12.pdf",
        title="Internet Dezember 2026",
        correspondent="Beispielnetz AG",
        type="Rechnung",
        tags=["Haushalt", "Offen"],
        created="2026-12-02",
        lines=[
            "Rechnung Nr. BN-889201",
            "Tarif: Glasfaser 300",
            "Betrag: 39,90 EUR",
            "Bitte überweisen bis 16.12.2026",
            "IBAN: AT61 1904 3002 3457 3201",
            "BIC: BKAUATWW",
        ],
    ),
    dict(
        file="versicherung-polizze.pdf",
        title="Haushaltsversicherung Polizze",
        correspondent="Demo Versicherung AG",
        type="Vertrag",
        tags=["Versicherung", "Wichtig"],
        created="2026-01-15",
        lines=[
            "Polizze Nr. HV-2026-000123",
            "Versicherte Adresse: Beispielgasse 1, 1010 Wien",
            "Versicherungssumme: 60.000 EUR",
            "Jahresprämie: 184,20 EUR",
            "Laufzeit bis 31.12.2027",
        ],
    ),
    dict(
        file="kfz-versicherung.pdf",
        title="Kfz-Versicherung Jahresvorschreibung",
        correspondent="Demo Versicherung AG",
        type="Rechnung",
        tags=["Versicherung", "Auto", "Offen"],
        created="2026-12-10",
        lines=["Vorschreibung 2027", "Kennzeichen: W-12345X", "Prämie: 612,00 EUR", "Fällig am 15.01.2027"],
    ),
    dict(
        file="arbeitsvertrag.pdf",
        title="Arbeitsvertrag",
        correspondent="Beispiel Software GmbH",
        type="Vertrag",
        tags=["Arbeit", "Wichtig"],
        created="2025-03-01",
        lines=[
            "Dienstvertrag zwischen Beispiel Software GmbH und Max Mustermann",
            "Beginn: 01.03.2025",
            "Wochenarbeitszeit: 38,5 Stunden",
            "Kündigungsfrist: 3 Monate",
        ],
    ),
    dict(
        file="lohnzettel-2026-11.pdf",
        title="Lohnzettel November 2026",
        correspondent="Beispiel Software GmbH",
        type="Lohnzettel",
        tags=["Arbeit"],
        created="2026-11-30",
        lines=["Abrechnung 11/2026", "Brutto: 3.500,00 EUR", "Netto: 2.402,18 EUR"],
    ),
    dict(
        file="arztbrief.pdf",
        title="Befund Hausarzt",
        correspondent="Dr. Erika Beispiel",
        type="Brief",
        tags=["Gesundheit"],
        created="2026-10-07",
        lines=[
            "Kontrolluntersuchung vom 07.10.2026",
            "Alle Werte im Normbereich.",
            "Nächste Kontrolle in 12 Monaten empfohlen.",
        ],
    ),
    dict(
        file="mietvertrag.pdf",
        title="Mietvertrag Wohnung",
        correspondent="Hausverwaltung Muster",
        type="Vertrag",
        tags=["Wohnung", "Wichtig"],
        created="2024-07-01",
        lines=[
            "Mietobjekt: Beispielgasse 1/5, 1010 Wien",
            "Mietbeginn: 01.07.2024",
            "Hauptmietzins: 820,00 EUR monatlich",
            "Kaution: 2.460,00 EUR",
        ],
    ),
    dict(
        file="betriebskosten-2026.pdf",
        title="Betriebskostenabrechnung 2025",
        correspondent="Hausverwaltung Muster",
        type="Rechnung",
        tags=["Wohnung", "Offen"],
        created="2026-06-20",
        lines=[
            "Abrechnung Betriebskosten 2025",
            "Nachzahlung: 143,55 EUR",
            "Bitte überweisen bis 31.07.2026",
            "IBAN: DE89 3704 0044 0532 0130 00",
        ],
    ),
    dict(
        file="steuerbescheid-2025.pdf",
        title="Einkommensteuerbescheid 2025",
        correspondent="Finanzamt Beispielstadt",
        type="Bescheid",
        tags=["Steuer", "Wichtig"],
        created="2026-09-12",
        lines=[
            "Bescheid über die Einkommensteuer 2025",
            "Gutschrift: 412,00 EUR",
            "Die Gutschrift wird auf das bekannte Konto überwiesen.",
        ],
    ),
    dict(
        file="kassenbon-baumarkt.pdf",
        title="Kassenbon Baumarkt",
        correspondent="Musterbaumarkt",
        type="Beleg",
        tags=["Haushalt", "Garantie"],
        created="2026-12-18",
        lines=[
            "Akkubohrschrauber 18V   89,99 EUR",
            "Bitset 32-teilig        14,99 EUR",
            "Summe                  104,98 EUR",
            "Garantie: 2 Jahre ab Kaufdatum",
        ],
    ),
    dict(
        file="handy-vertrag.pdf",
        title="Handyvertrag Auftragsbestätigung",
        correspondent="Beispielnetz AG",
        type="Vertrag",
        tags=["Haushalt"],
        created="2026-04-03",
        lines=[
            "Tarif: Mobil 20 GB",
            "Grundgebühr: 14,90 EUR monatlich",
            "Mindestvertragsdauer: 24 Monate",
            "Kündbar ab 03.04.2028",
        ],
    ),
]


def render(doc):
    c = canvas.Canvas(str(OUT / doc["file"]), pagesize=A4)
    c.setTitle(doc["title"])
    w, h = A4
    c.setFont("Helvetica-Bold", 16)
    c.drawString(20 * mm, h - 25 * mm, doc["correspondent"])
    c.setFont("Helvetica", 9)
    c.drawString(20 * mm, h - 31 * mm, "Musterstraße 10 · 1010 Wien · beispiel@example.com")
    c.drawString(20 * mm, h - 50 * mm, SENDER)
    c.setFont("Helvetica", 10)
    c.drawRightString(w - 20 * mm, h - 50 * mm, "Wien, " + ".".join(reversed(doc["created"].split("-"))))
    c.setFont("Helvetica-Bold", 13)
    c.drawString(20 * mm, h - 70 * mm, doc["title"])
    c.setFont("Helvetica", 11)
    y = h - 82 * mm
    for line in doc["lines"]:
        c.drawString(20 * mm, y, line)
        y -= 7 * mm
    c.setFont("Helvetica-Oblique", 8)
    c.drawString(
        20 * mm, 15 * mm, "Beispieldokument für die Paperdeck-Demo. Alle Angaben sind frei erfunden."
    )
    c.showPage()
    c.save()


for d in DOCS:
    render(d)
(OUT / "documents.json").write_text(
    json.dumps(
        [{k: d[k] for k in ("file", "title", "correspondent", "type", "tags", "created")} for d in DOCS],
        ensure_ascii=False,
        indent=1,
    )
)
print(len(DOCS), "documents in", OUT)
