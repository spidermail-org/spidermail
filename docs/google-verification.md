# Google OAuth verification: drafts

Drafts for the restricted-scope verification of the Google Cloud project "Spider Mail"
(`spider-mail-516405`). Written 2026-12-11 from Google's pages read that day:
`developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification`
and `support.google.com/cloud/answer/13464325`. Re-read them before submitting; Google changes the form.

Every sentence in the justification is a claim about the app. If the code changes, change the text.

## State on 2026-12-11 (submitted)

- Branding: home page, privacy policy, terms, authorized domain `spidermail.app` and the logo
  (`design/google-verification/logo-120.png`) are saved. Google's automatic branding check passed
  and the branding is published ("verified and is being shown to users").
- Publishing status: In production. Until data access is verified: "unverified app" warning and
  the 100-user lifetime cap (2 used).
- Scope declared: `https://mail.google.com/` (restricted). Feature type chosen: "Email client".
- Demo video: unlisted, https://youtu.be/lNpsXjgK094 (3 min 19 s; search and account removal are
  not shown in it).
- Data access verification: submitted, status "under review". Google writes to the developer
  contact address.
- The submission form made the owner acknowledge that a Cloud App Security Assessment (CASA),
  recertified annually, is required for restricted scopes. See section 2 before answering Google
  about it.
- The justification box allows 1,000 characters, so a shortened text was submitted (section 1a).

## 1. Scope justification (paste into "How will the scopes be used?")

Scope: `https://mail.google.com/`

> Spider Mail is a native macOS email client. The user adds their Gmail account and the app shows,
> searches, sends and organises their mail, the same way Apple Mail or Thunderbird does.
>
> The app talks to Gmail only over IMAP (imap.gmail.com:993) and SMTP (smtp.gmail.com:465), signing
> in with OAuth 2.0 (XOAUTH2). Google's IMAP and SMTP servers accept only the
> `https://mail.google.com/` scope for XOAUTH2. The narrower Gmail scopes (gmail.readonly,
> gmail.modify, gmail.send and others) apply to the Gmail REST API, which the app does not use, so
> no narrower scope can work.
>
> What the app does with this access, all of it started by the user and visible in the app:
> - Reads the folder list, message headers and message bodies, to show the inbox and conversations.
> - Searches mail (on the Mac, and with IMAP SEARCH on the server).
> - Sends mail the user writes, and saves drafts to the Drafts folder.
> - Marks messages read or unread, stars them, archives them, moves them between folders, and
>   moves them to Trash.
> - Permanently deletes a message only from Trash or Spam, after the user confirms.
>
> Where the data goes:
> - Mail is downloaded straight from Google to the user's Mac and stored there in an encrypted
>   database (SQLCipher). The key and the OAuth tokens are in the macOS Keychain.
> - The developer runs no server that receives, stores or relays mail or tokens. There is no
>   Spider Mail account. The app has no analytics and no crash reporting.
> - Mail content leaves the Mac only when the user asks for it: sending a message, or using an
>   optional AI feature (summarise, translate, suggest a reply, ask a question) that is off by
>   default. When the user turns it on and picks an AI provider themselves, the text of the
>   messages involved in that one request is sent to that provider, on the user's click, to
>   produce the answer shown to them. It is not used to train models and not used for
>   advertising. With the on-device model nothing leaves the Mac.
> - Every connection the app makes is listed for the user in an in-app network ledger.
>
> The app's source code is public: https://github.com/spidermail-org/spidermail
>
> Use of information received from Google APIs follows the Google API Services User Data Policy,
> including the Limited Use requirements.

### 1a. What was submitted (997 characters)

> Spider Mail is a native macOS email client. It talks to Gmail only over IMAP and SMTP, with OAuth
> 2.0 (XOAUTH2). Google's IMAP and SMTP servers accept only https://mail.google.com/ for XOAUTH2.
> The narrower Gmail scopes apply to the Gmail REST API, which the app does not use, so no narrower
> scope works.
>
> Use, always started by the user: read folders and messages; search; send mail and save drafts;
> mark read or unread, flag (star), archive, move, trash; permanently delete only from Trash or
> Spam after the user confirms.
>
> Mail goes from Google straight to the user's Mac and is stored there in an encrypted database;
> tokens are in the macOS Keychain. We run no server that receives mail or tokens, and the app has
> no analytics. Message text leaves the Mac only when the user sends mail or uses an optional AI
> feature, off by default, with a provider they choose. Source:
> https://github.com/spidermail-org/spidermail. Use follows the Google API Services User Data
> Policy, including Limited Use.

Check before pasting:
- The repository is public at that URL on the day of submission. If it is private, remove the line.
- The privacy page says the same things about AI providers as the paragraph above.

Application type, if the form asks: email client (native desktop). If the form asks whether data is
stored on or sent through a server of ours: no.

## 2. Security assessment question

Google's verification page says an assessment is needed "if you store or transmit restricted scope
data on servers". Google's user data policy page is broader and states no exemption for apps that
keep data on the user's device. The two disagree and neither states a cost.

Short answer to give if the reviewer asks:

> Spider Mail is a local client. Restricted-scope data goes from Google's servers to the user's Mac
> and nowhere else under our control: we operate no server that stores or transmits it, and we
> cannot access any user's mail or tokens. The source is public for inspection.

Do not agree to a paid assessment before Google states in writing that it applies to a local client.

## 3. Demo video script

Google's rules for the video: unlisted on YouTube, the sign-in flow in English, the app name on the
consent screen, the OAuth client ID visible in the browser's address bar, and each use of the scope
shown. Aim for 3 to 4 minutes. No narration is required; on-screen captions are enough.

Before recording:
- Use a throwaway Gmail account with made-up mail, or the demo mailbox look. No real mail on screen.
- Remove that account from Spider Mail first so the recording starts with sign-in.
- Use the notarized build, in English, with the browser's address bar fully visible.

Shots:

1. **The app (10 s).** Spider Mail open with no account. Caption: "Spider Mail, a native macOS
   email client."
2. **Start sign-in (10 s).** Click Add Account, then "Continue with Google". The system browser opens.
3. **Consent screen (30 s).** Pause on Google's page. Click into the address bar and scroll or widen
   it so `client_id=...apps.googleusercontent.com` can be read. Caption: "OAuth client ID".
   Show the app name "Spider Mail" and the permission line for the mail scope. Click Continue.
4. **Back in the app (15 s).** The browser says sign-in is done; the app shows the inbox loading.
   Caption: "Mail is downloaded from Gmail to this Mac over IMAP."
5. **Read (20 s).** Open a message, then a conversation. Caption: "Read: message bodies."
6. **Search (15 s).** Type a word in search; results appear. Caption: "Search."
7. **Send (30 s).** Compose a new message to the same account, send it, show it arrive. Caption:
   "Send: SMTP with the same sign-in."
8. **Organise (30 s).** Mark unread, flag (Gmail's star), archive one message, move one to Trash. Caption: "Flags,
   archive and Trash, same as in Gmail."
9. **Permanent delete (20 s).** Open Trash, delete one message for good, show the confirmation
   dialog, confirm. Caption: "Permanent delete: only from Trash, only after confirming."
10. **Where data lives (30 s).** Open Window > Network Activity and scroll it: only Google's mail
    servers. Caption: "Every connection is listed. The developer has no server."
11. **Remove account (15 s).** Settings > Accounts > remove the account. Caption: "Removing the
    account deletes its mail and tokens from this Mac."

Leave out the AI features unless you want them reviewed in the video. They are covered in the text.

## 4. Order of steps

1. Upload the logo on the Branding page and save.
2. Record the video, upload it to YouTube as Unlisted, keep the link.
3. Audience > Publish app. From this moment the 100-user lifetime cap counts and cannot be reset.
4. Verification Center: paste the justification, add the video link, submit.
5. Answer Google's emails (they go to the developer contact address). Review can take several weeks.
