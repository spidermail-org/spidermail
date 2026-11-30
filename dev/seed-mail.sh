#!/bin/sh
# Sends a few test messages to alice@spider.test on the local GreenMail server.
set -eu
SMTP="smtp://127.0.0.1:3025"
send() { # from, subject, content-type, body
  printf 'From: %s\r\nTo: alice@spider.test\r\nSubject: %s\r\nDate: %s\r\nMessage-ID: <%s@spider.test>\r\nMIME-Version: 1.0\r\nContent-Type: %s\r\n\r\n%s\r\n' \
    "$1" "$2" "$(LC_ALL=C date -R)" "$(uuidgen)" "$3" "$4" |
    curl -s --url "$SMTP" --mail-from "${1##*<}" --mail-rcpt alice@spider.test --upload-file - 
}
send 'Elin Lindqvist <elin@northwind.example>' 'Invoice from Northwind' 'text/plain; charset=utf-8' 'The invoice is attached.'
send 'Tomas Oliveira <tomas@ride.example>' 'Re: Saturday ride' 'text/plain; charset=utf-8' 'Route is up. 84 km.'
send '=?UTF-8?B?w4VzYSBCasO2cms=?= <asa@studio.example>' '=?UTF-8?Q?F=C3=B6rslag_f=C3=B6r_tryck?= =?UTF-8?B?IOKAkyB2Mg==?=' 'text/plain; charset=utf-8' 'Unicode subject test.'
send 'Papier Weekly <news@papier.example>' 'The autumn issue' 'text/html; charset=utf-8' '<p>Notebooks</p><img src="https://papier.us1.list-manage.com/track/open.php?u=8f3a" width="1" height="1"><a href="https://papier.example/autumn?utm_source=nl&mc_eid=8f3a">Shop</a>'
echo "seeded"
