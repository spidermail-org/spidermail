#!/usr/bin/env python3
"""Generates the MIME parser fixture corpus in Tests/Fixtures/mime.

Each fixture is a hand-built .eml that exercises one known-ugly case from real mail,
plus expectations.json describing what a correct parser must extract.
Run from the repo root:  python3 dev/make-mime-fixtures.py
"""
import base64
import json
import pathlib

OUT = pathlib.Path("Tests/Fixtures/mime")
OUT.mkdir(parents=True, exist_ok=True)
CRLF = b"\r\n"
PNG_1PX = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg=="
)
fixtures, expectations = {}, {}


def msg(lines, eol=CRLF):
    """Join header/body lines (str or bytes) with the given line ending."""
    return eol.join(l if isinstance(l, bytes) else l.encode("ascii") for l in lines) + eol


def add(name, data, **expect):
    fixtures[name] = data
    expectations[name] = expect


H = ["From: Elin Lindqvist <elin@northwind.example>", "To: alice@spider.test",
     "Date: Mon, 30 Nov 2026 11:22:01 +0000", "MIME-Version: 1.0"]

add("01-no-content-type",
    msg(H + ["Subject: No content type", "", "Hello plain world."]),
    subject="No content type", text_contains="Hello plain world.", attachments=[])

add("02-quoted-printable-latin1",
    msg(H + ["Subject: QP latin1", "Content-Type: text/plain; charset=iso-8859-1",
             "Content-Transfer-Encoding: quoted-printable", "",
             "Caf=E9 cr=E8me, soft=", "break joined."]),
    subject="QP latin1", text_contains="Café crème, softbreak joined.", attachments=[])

add("03-windows-1252-8bit",
    msg(H + ["Subject: Smart quotes", "Content-Type: text/plain; charset=windows-1252",
             "Content-Transfer-Encoding: 8bit", "", b"He said \x93ship it\x94 \x96 then left."]),
    subject="Smart quotes", text_contains="He said “ship it” – then left.", attachments=[])

html_b64 = base64.encodebytes("<html><body><p>Grüße aus Berlin</p></body></html>".encode()).decode().strip()
add("04-base64-utf8-html",
    msg(H + ["Subject: Base64 HTML", "Content-Type: text/html; charset=UTF-8",
             "Content-Transfer-Encoding: base64", ""] + html_b64.splitlines()),
    subject="Base64 HTML", html_contains="Grüße aus Berlin", attachments=[])

png_b64 = base64.encodebytes(PNG_1PX).decode().strip().splitlines()
add("05-alternative-with-related-inline-image",
    msg(H + ["Subject: Newsletter with logo", 'Content-Type: multipart/alternative; boundary="ALT"', "",
             "--ALT", "Content-Type: text/plain; charset=utf-8", "", "Plain version.",
             "--ALT", 'Content-Type: multipart/related; boundary="REL"', "",
             "--REL", "Content-Type: text/html; charset=utf-8", "",
             '<p>HTML version <img src="cid:logo@papier"></p>',
             "--REL", "Content-Type: image/png", "Content-Transfer-Encoding: base64",
             "Content-ID: <logo@papier>", "Content-Disposition: inline", ""] + png_b64 +
            ["--REL--", "--ALT--"]),
    subject="Newsletter with logo", text_contains="Plain version.", html_contains="HTML version",
    attachments=[], inline_cids=["logo@papier"])

pdf_b64 = base64.encodebytes(b"%PDF-1.4 fake").decode().strip().splitlines()
add("06-rfc2231-utf8-filename",
    msg(H + ["Subject: CV attached", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain; charset=utf-8", "", "See attached.",
             "--MIX", "Content-Type: application/pdf",
             "Content-Disposition: attachment; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf",
             "Content-Transfer-Encoding: base64", ""] + pdf_b64 + ["--MIX--"]),
    subject="CV attached", text_contains="See attached.", attachments=["résumé.pdf"])

add("07-rfc2231-continuations",
    msg(H + ["Subject: Long filename", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain", "", "Long name.",
             "--MIX", "Content-Type: application/pdf",
             "Content-Disposition: attachment;",
             " filename*0*=UTF-8''Q4%20print%20run%20;",
             " filename*1*=proofs%20%E2%80%93%20v3.pdf",
             "Content-Transfer-Encoding: base64", ""] + pdf_b64 + ["--MIX--"]),
    subject="Long filename", text_contains="Long name.", attachments=["Q4 print run proofs – v3.pdf"])

add("08-rfc2047-encoded-filename",
    msg(H + ["Subject: Outlook style name", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain", "", "Encoded-word name.",
             "--MIX", 'Content-Type: application/pdf; name="=?UTF-8?B?RsO2cnNsYWcucGRm?="',
             'Content-Disposition: attachment; filename="=?UTF-8?B?RsO2cnNsYWcucGRm?="',
             "Content-Transfer-Encoding: base64", ""] + pdf_b64 + ["--MIX--"]),
    subject="Outlook style name", text_contains="Encoded-word name.", attachments=["Förslag.pdf"])

add("09-lf-only-line-endings",
    msg(H + ["Subject: LF only", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain; charset=utf-8", "", "Unix line endings.",
             "--MIX--"], eol=b"\n"),
    subject="LF only", text_contains="Unix line endings.", attachments=[])

add("10-missing-closing-boundary",
    msg(H + ["Subject: Truncated", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain; charset=utf-8", "", "Sender forgot the end."]),
    subject="Truncated", text_contains="Sender forgot the end.", attachments=[])

add("11-forwarded-message-rfc822",
    msg(H + ["Subject: Fwd: Original", 'Content-Type: multipart/mixed; boundary="MIX"', "",
             "--MIX", "Content-Type: text/plain", "", "Forwarding this.",
             "--MIX", "Content-Type: message/rfc822", "Content-Disposition: attachment", "",
             "From: Anna Roth <anna@studio.example>", "Subject: Original", "Date: Sun, 29 Nov 2026 09:00:00 +0000",
             "Content-Type: text/plain", "", "Inner body.", "--MIX--"]),
    subject="Fwd: Original", text_contains="Forwarding this.", embedded_subject="Original")

add("12-shift-jis",
    msg(H + ["Subject: =?ISO-2022-JP?B?GyRCRnxLXDhsGyhC?=", "Content-Type: text/plain; charset=Shift_JIS",
             "Content-Transfer-Encoding: 8bit", "", "日本語のメールです。".encode("shift_jis")]),
    subject="日本語", text_contains="日本語のメールです。", attachments=[])

add("13-folded-encoded-subject",
    msg(H + ["Subject: =?UTF-8?Q?F=C3=B6rslag_f=C3=B6r_tryck?=",
             " =?UTF-8?B?IOKAkyB2Mg==?=", "Content-Type: text/plain", "", "Folded."]),
    subject="Förslag för tryck – v2", text_contains="Folded.", attachments=[])

add("14-unquoted-boundary-preamble-epilogue",
    msg(H + ["Subject: Preamble", "Content-Type: multipart/mixed; BOUNDARY=simple-42", "",
             "This is a multi-part message in MIME format.",
             "--simple-42", "Content-Type: text/plain", "", "Real body.",
             "--simple-42--", "Epilogue junk that must be ignored."]),
    subject="Preamble", text_contains="Real body.", text_not_contains="Epilogue", attachments=[])

add("15-mislabelled-charset",
    msg(H + ["Subject: Mislabelled", "Content-Type: text/plain; charset=us-ascii",
             "Content-Transfer-Encoding: 8bit", "", "A naïve café.".encode("utf-8")]),
    subject="Mislabelled", text_contains="naïve café", attachments=[])

for name, data in fixtures.items():
    (OUT / f"{name}.eml").write_bytes(data)
(OUT / "expectations.json").write_text(json.dumps(expectations, ensure_ascii=False, indent=2) + "\n")
print(f"wrote {len(fixtures)} fixtures to {OUT}")
