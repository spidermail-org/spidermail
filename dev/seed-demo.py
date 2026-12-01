#!/usr/bin/env python3
"""Fill the local GreenMail server with a made-up mailbox for screenshots and screen recordings.

    python3 dev/seed-demo.py            # wipe the two demo users and fill them again
    python3 dev/seed-demo.py arrive     # deliver one new reply now (the "mail arrives" shot)

Two users, created on the test server by their first delivery (GreenMail's rule: password = address):
alex@spider.test (personal) and alex@studio.test (work). Every person, company and message is
invented. Nothing here is a real credential and nothing leaves 127.0.0.1.
Shot list and launch command: dev/demo-video.md.
"""
import imaplib, smtplib, struct, sys, time, zlib
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from email.utils import format_datetime, formataddr

HOST, IMAP_PORT, SMTP_PORT = "127.0.0.1", 3143, 3025
ME = ("Alex Rivera", "alex@spider.test")
WORK = ("Alex Rivera", "alex@studio.test")
NOW = datetime.now(timezone.utc).astimezone()

TOMAS = ("Tomas Oliveira", "tomas@lakeloop.example")
RIDE_IDS = ["<ride-1@lakeloop.example>", "<ride-2@spider.test>"]


def at(days, hour, minute):
    return (NOW - timedelta(days=days)).replace(hour=hour, minute=minute, second=0, microsecond=0)


def ago(days=0, hours=0, minutes=0):
    """Today: that long before now. Earlier days: a daytime clock time, so nothing arrives at 3 a.m."""
    if days == 0:
        return NOW - timedelta(hours=hours, minutes=minutes)
    return at(days, 19 - hours, (hours * 17 + minutes) % 60)


# Already read, although recent.
READ = {"Saturday ride", "Your receipt from Fjord Coffee", "Your parcel is on its way", "20% off glazes this week", "Lease renewal"}


def png(width, height, top, bottom):
    """A vertical gradient as a PNG, so newsletters and photos have pictures without any file or host."""
    rows = b""
    for y in range(height):
        t = y / max(1, height - 1)
        rows += b"\x00" + bytes(round(a + (b - a) * t) for a, b in zip(top, bottom)) * width
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def pdf(lines):
    """A one-page PDF with a few lines of text."""
    text = "BT /F1 16 Tf 72 720 Td 22 TL " + " ".join(f"({l}) Tj T*" for l in lines) + " ET"
    objs = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        f"<< /Length {len(text)} >>\nstream\n{text}\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out, offsets = "%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out)); out += f"{i} 0 obj\n{o}\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n" + "".join(f"{o:010d} 00000 n \n" for o in offsets)
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n"
    return out.encode("latin-1")


def mail(sender, to, subject, when, text, *, html=None, mid=None, reply_to=None, refs=None, headers=None, attachments=()):
    m = EmailMessage()
    m["From"], m["To"], m["Subject"] = formataddr(sender), formataddr(to), subject
    m["Date"] = format_datetime(when)
    m["Message-ID"] = mid or f"<{abs(hash((subject, when.isoformat())))}@{sender[1].split('@')[1]}>"
    if reply_to:
        m["In-Reply-To"] = reply_to
        m["References"] = " ".join((refs or []) + [reply_to]) if refs else reply_to
    for k, v in (headers or {}).items():
        m[k] = v
    m.set_content(text)
    if html:
        m.add_alternative(html, subtype="html")
    for name, kind, data in attachments:
        main, sub = kind.split("/")
        if main == "text":
            m.add_attachment(data, subtype=sub.split(";")[0], filename=name, params={"method": "REQUEST"} if sub.startswith("calendar") else None)
        else:
            m.add_attachment(data, maintype=main, subtype=sub, filename=name)
    return m, when


def page(title, colour, body, footer):
    banner = "data:image/png;base64," + __import__("base64").b64encode(png(8, 60, colour[0], colour[1])).decode()
    return f"""<html><body style="margin:0;background:#f4f2ee;font-family:-apple-system,Helvetica,Arial,sans-serif;color:#222">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px">
<table role="presentation" width="560" cellpadding="0" cellspacing="0" style="background:#fff;border-radius:14px;overflow:hidden">
<tr><td><img src="{banner}" width="560" height="150" alt="" style="display:block;width:100%;height:150px"></td></tr>
<tr><td style="padding:28px 32px"><h1 style="margin:0 0 12px;font-size:24px">{title}</h1>{body}</td></tr>
<tr><td style="padding:18px 32px;border-top:1px solid #eee;font-size:12px;color:#888">{footer}</td></tr>
</table></td></tr></table></body></html>"""


def personal():
    inbox, sent = [], []
    # A conversation with one of mine in the middle; `arrive` adds Tomas's next reply live.
    inbox.append(mail(TOMAS, ME, "Saturday ride", at(1, 18, 20), "Anyone up for a long one on Saturday? Thinking the lake loop.\n\nTomas", mid=RIDE_IDS[0]))
    sent.append(mail(ME, TOMAS, "Re: Saturday ride", at(1, 19, 2), "In. Can we start at 8 so I am back by lunch?\n\n> Anyone up for a long one on Saturday? Thinking the lake loop.", mid=RIDE_IDS[1], reply_to=RIDE_IDS[0]))

    inbox.append(mail(("Elin Lindqvist", "elin@northwind.example"), ME, "Invoice from Northwind", ago(hours=1, minutes=10),
        "Hi Alex,\n\nThe invoice for November is attached. Payment terms as before, 30 days.\n\nThanks for the quick turnaround on the last batch.\n\nElin",
        attachments=[("Northwind-2026-041.pdf", "application/pdf", pdf(["Northwind Studio", "Invoice 2026-041", "November design work: 1,840.00 EUR", "Due in 30 days"]))]))

    inbox.append(mail(("Maya Chen", "maya@harborlettings.example"), ME, "Lease renewal", ago(days=1, hours=2),
        "Hi Alex,\n\nThe renewal is ready. Could you sign page 4 and send it back by Friday?\n\nThe rent stays the same for another year.\n\nMaya"))

    inbox.append(mail(("Åsa Björk", "asa@tryckeriet.example"), ME, "Förslag för tryck, v2", ago(days=1, hours=6),
        "Hej Alex,\n\nSecond round of the cover. I kept the paper stock you liked and moved the title up a little.\n\nTell me what you think.\n\nÅsa"))

    inbox.append(mail(("Ravi Menon", "ravi@menon.example"), ME, "Photos from the trip", ago(days=2, hours=3),
        "Uploaded the good ones. The rest are blurry, as promised.\n\nThe one from the ridge is my favourite.\n\nRavi",
        attachments=[("ridge.png", "image/png", png(640, 420, (252, 196, 140), (88, 74, 150))), ("lake.png", "image/png", png(640, 420, (150, 200, 235), (40, 80, 120)))]))

    day = (NOW + timedelta(days=9)).replace(hour=19, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
    ics = "\r\n".join(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Demo//EN", "METHOD:REQUEST", "BEGIN:VEVENT", "UID:dinner-14@weber.example",
        "SEQUENCE:0", "SUMMARY:Dinner at Brasa", "LOCATION:Brasa\\, Harbour Street 12", f"DTSTAMP:{NOW.astimezone(timezone.utc):%Y%m%dT%H%M%SZ}",
        f"DTSTART:{day:%Y%m%dT%H%M%SZ}", f"DTEND:{day + timedelta(hours=2):%Y%m%dT%H%M%SZ}",
        "ORGANIZER;CN=Jonas Weber:mailto:jonas@weber.example", "ATTENDEE;CN=Alex Rivera;RSVP=TRUE:mailto:alex@spider.test", "END:VEVENT", "END:VCALENDAR", ""])
    inbox.append(mail(("Jonas Weber", "jonas@weber.example"), ME, "Dinner at Brasa", ago(days=3, hours=1),
        "Table is booked for seven. Tell me if that changes.\n\nJonas", attachments=[("invite.ics", "text/calendar", ics)]))

    # A longer conversation.
    p = ("Priya Nair", "priya@nair.example"); ids = [f"<talk-{i}@demo.example>" for i in range(4)]
    inbox.append(mail(p, ME, "Draft of the talk", ago(days=4, hours=8), "Here is the outline. Twenty minutes, three sections. Too much?\n\nPriya", mid=ids[0]))
    sent.append(mail(ME, p, "Re: Draft of the talk", ago(days=4, hours=6), "Not too much. I would cut the history part and open with the demo.", mid=ids[1], reply_to=ids[0]))
    inbox.append(mail(p, ME, "Re: Draft of the talk", ago(days=4, hours=5), "Good call. Demo first, then the why. I will send slides tomorrow.", mid=ids[2], reply_to=ids[1], refs=ids[:1]))
    sent.append(mail(ME, p, "Re: Draft of the talk", ago(days=4, hours=4), "Perfect. Happy to do a dry run on Thursday.", mid=ids[3], reply_to=ids[2], refs=ids[:2]))

    # Waiting for Reply: mine, four days old, no answer.
    sent.append(mail(ME, ("Lukas Brandt", "lukas@brandtcycles.example"), "Quote for the bike fit", ago(days=4, hours=1),
        "Hi Lukas,\n\nCould you send me a quote for a full bike fit, and tell me which days you have free next month?\n\nThanks,\nAlex"))

    # Updates.
    inbox.append(mail(("Harbor Bank", "no-reply@harborbank.example"), ME, "Your verification code is 482913", ago(hours=3),
        "Your verification code is 482913. It expires in 10 minutes.\n\nIf you did not ask for it, ignore this message.", headers={"Auto-Submitted": "auto-generated"}))
    inbox.append(mail(("Fjord Coffee", "receipts@fjordcoffee.example"), ME, "Your receipt from Fjord Coffee", ago(hours=5),
        "Flat white 4.20\nCinnamon bun 3.60\nTotal 7.80 EUR\n\nThank you.",
        html=page("Thanks for stopping by", ((120, 84, 60), (60, 40, 30)), "<p>Flat white, 4.20<br>Cinnamon bun, 3.60</p><p><b>Total 7.80 EUR</b></p>", "Fjord Coffee, Quay 3"),
        headers={"Auto-Submitted": "auto-generated"}))
    inbox.append(mail(("Nordpost", "tracking@nordpost.example"), ME, "Your parcel is on its way", ago(days=1, hours=4),
        "Your parcel from Papier is on its way. Expected Thursday.\n\nTrack it: https://nordpost.example/track/NP48213?utm_source=mail&utm_campaign=shipped",
        html=page("Your parcel is on its way", ((70, 110, 190), (30, 50, 110)), '<p>Your parcel from Papier is expected on <b>Thursday</b>.</p><p><a href="https://nordpost.example/track/NP48213?utm_source=mail&utm_campaign=shipped&mc_eid=7c1e">Track your parcel</a></p>', "Nordpost"),
        headers={"Auto-Submitted": "auto-generated"}))
    inbox.append(mail(("atlas/docs", "notifications@forge.example"), ME, "[atlas/docs] Fix typo in the install guide (#42)", ago(days=2, hours=7),
        "mkoenig opened a pull request.\n\nFixes a typo in step 3 of the install guide.", headers={"List-Id": "atlas/docs <docs.atlas.forge.example>", "Precedence": "list"}))

    # Promos: newsletters with a tracking pixel and a remote picture (blocked), and pictures that travel inside the message.
    def promo(sender, subject, when, title, colours, text, host):
        html = page(title, colours,
            f'<p>{text}</p><p><img src="https://img.{host}/hero.jpg" width="496" height="200" alt="Picture from {sender[0]}"></p>'
            f'<p><a href="https://{host}/shop?utm_source=newsletter&utm_medium=email&mc_eid=4be1">Have a look</a></p>'
            f'<img src="https://track.{host}/open.gif?u=4be1" width="1" height="1" alt="">',
            f'You get this because you subscribed. <a href="https://{host}/unsubscribe">Unsubscribe</a>')
        return mail(sender, ME, subject, when, text, html=html,
            headers={"List-Unsubscribe": f"<mailto:unsubscribe@{host.split('.')[0]}.spider.test?subject=unsubscribe>", "List-Id": f"<news.{host}>", "Precedence": "bulk"})
    inbox.append(promo(("Papier Weekly", "news@papier.example"), "The autumn issue", ago(hours=7), "The autumn issue", ((214, 120, 70), (120, 50, 60)), "New notebooks, a paper we have wanted to stock for years, and a short piece on ink.", "papier.example"))
    inbox.append(promo(("Kiln & Clay", "hello@kilnandclay.example"), "20% off glazes this week", ago(days=1, hours=9), "Glaze week", ((90, 150, 140), (30, 70, 80)), "Every glaze is 20% off until Sunday, including the new celadon.", "kilnandclay.example"))
    inbox.append(promo(("Nordic Trails", "routes@nordictrails.example"), "New routes for October", ago(days=3, hours=5), "Six new routes", ((120, 160, 90), (40, 70, 50)), "Six new gravel routes, from two hours to two days, with maps you can keep.", "nordictrails.example"))
    return inbox, sent, {"Lease renewal"}


def work():
    inbox, sent = [], []
    inbox.append(mail(("Hana Sato", "hana@studio.test"), WORK, "Friday review moved to 10:30", ago(hours=2), "Moving the review to 10:30 so the print team can join. Same room.\n\nHana"))
    inbox.append(mail(("Diego Marín", "diego@studio.test"), WORK, "Cover files for Northwind", ago(days=1, hours=1), "Final cover files are in the shared folder. Can you check the spine width before I send them?\n\nDiego"))
    inbox.append(mail(("Studio Payroll", "payroll@studio.test"), WORK, "Your payslip for November", ago(days=2), "Your payslip for November is ready in the staff portal.", headers={"Auto-Submitted": "auto-generated"}))
    return inbox, sent, set()


def ensure_user(address):
    with smtplib.SMTP(HOST, SMTP_PORT) as s:
        s.sendmail("setup@spider.test", [address], f"Subject: setup\r\nFrom: setup@spider.test\r\nTo: {address}\r\n\r\ncreates the mailbox\r\n")
    for _ in range(40):
        try:
            c = imaplib.IMAP4(HOST, IMAP_PORT); c.login(address, address); return c
        except imaplib.IMAP4.error:
            time.sleep(0.25)
    sys.exit(f"could not log in as {address}")


def fill(address, build):
    c = ensure_user(address)
    for folder in ["Sent", "Drafts", "Archive", "Trash", "Junk", "Snoozed"]:
        c.create(folder)
    for folder in ["INBOX", "Sent", "Drafts", "Archive", "Trash", "Junk", "Snoozed"]:
        if c.select(folder)[0] == "OK":
            c.store("1:*", "+FLAGS", "\\Deleted"); c.expunge()
    inbox, sent, flagged = build()
    for folder, messages, base in (("INBOX", inbox, ""), ("Sent", sent, "\\Seen")):
        for m, when in sorted(messages, key=lambda x: x[1]):
            old = when < NOW - timedelta(days=2)
            flags = " ".join(f for f in [base or ("\\Seen" if old or m["Subject"] in READ else ""), "\\Flagged" if m["Subject"] in flagged else ""] if f)
            c.append(folder, f"({flags})", imaplib.Time2Internaldate(when.timestamp()), m.as_bytes())
    c.logout()
    print(f"{address}: {len(inbox)} in INBOX, {len(sent)} in Sent")


def arrive():
    m, _ = mail(TOMAS, ME, "Re: Saturday ride", datetime.now(timezone.utc).astimezone(), "Route is up. 84 km, mostly flat, coffee stop at the lake.\n\nTomas",
                reply_to=RIDE_IDS[1], refs=RIDE_IDS[:1], mid=f"<ride-{int(time.time())}@lakeloop.example>")
    with smtplib.SMTP(HOST, SMTP_PORT) as s:
        s.send_message(m, from_addr=TOMAS[1], to_addrs=[ME[1]])
    print("delivered: Re: Saturday ride")


if __name__ == "__main__":
    if sys.argv[1:] == ["arrive"]:
        arrive()
    elif not sys.argv[1:]:
        fill(ME[1], personal); fill(WORK[1], work)
    else:
        sys.exit(__doc__)
