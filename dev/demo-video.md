# Recording the hero video

A real recording of the app for the site's hero, using only made-up mail.

## 1. Prepare (2 minutes)

```sh
docker compose -f dev/docker-compose.yml up -d     # the local test mail server
python3 dev/seed-demo.py                           # wipes and refills the two demo mailboxes
dev/run-demo.sh                                    # opens the app on the demo profile
```

- The demo profile has its own store and account list. Your real accounts cannot appear in it.
  You can leave your normal Spider Mail closed or open; they do not share anything but settings.
- Two accounts appear: `alex@spider.test` (personal, 15 messages) and `alex@studio.test` (work, 3).
- Opening a message marks it read. Run `python3 dev/seed-demo.py` again before every take, then
  quit and reopen the app with `dev/run-demo.sh`.
- To record the first-launch steps, start it with `SPIDER_DEV_ONBOARDING=1 dev/run-demo.sh`. To see
  the trial chip or the trial-ended screen, `SPIDER_DEV_LICENSE=trial` or `=expired` (Debug only).
- Settings are shared with your normal app (undo window, AI, agents). Check Settings before recording
  if you changed any of them.

## 2. Set up the screen

- Appearance: Light. Plain wallpaper, or record the window only.
- Record the app window only, never the full screen: the menu bar and Dock show your own things.
- Window size about 1280 x 800 points, so text stays readable when the video is shown 1040 px wide.
- Turn on Do Not Disturb so no notification from another app crosses the window.
- Recorder: QuickTime (File > New Screen Recording > Record Selected Window) is enough. A tool that
  smooths the pointer and zooms on clicks, like the ones bytemail and Bloop appear to use, looks better.
- Move the pointer slowly and pause one second after each click. Do not narrate; the video plays muted.

## 3. Shot list (about 35 seconds in total)

Record each shot as its own take if that is easier; they are cut together afterwards.

| # | Seconds | What to do | What it shows |
|---|---|---|---|
| 1 | 0-4 | Start on All inboxes, All tab. Do nothing for two seconds. | The three panes, two accounts in one inbox |
| 2 | 4-8 | Click Updates, then Promos, then back to Primary. | Inbox tabs sorted on the Mac |
| 3 | 8-13 | Click "Saturday ride". In a terminal you prepared beforehand, run `python3 dev/seed-demo.py arrive`. Wait for the new bubble. | Conversations as chat, mail arriving by push |
| 4 | 13-20 | Type "Perfect. See you at 8." in the reply bar and send. Let the Undo bar run for three seconds. | Quick reply, Undo Send |
| 5 | 20-25 | Click "The autumn issue" in Promos. Hold on the blocked-images notice. Do not click Load Images. | Remote content blocked, trackers removed |
| 6 | 25-30 | Open Window > Network Activity. Hold three seconds. | The ledger, which is the product's point |
| 7 | 30-35 | Back in the main window, click "Lease renewal", press `e` to archive, then click Undo. | Keyboard, undo for everything |

Optional extra shots, if you want a longer cut or separate clips for the feature cards:

- "Your verification code is 482913" in Updates: the Copy code chip.
- "Dinner at Brasa": the invitation card with Accept, Maybe, Decline.
- "Invoice from Northwind": the attachment strip and Quick Look of the PDF.
- Sidebar > To Reply and Waiting: both have entries.
- Search: type `from:maya` or `has:attachment`.
- Snooze "Förslag för tryck, v2" until tomorrow.

Why shot 5 stops before Load Images: the newsletter's remote pictures point at made-up `.example`
hosts, so loading them would show broken images. The pictures you do see travel inside the message.

Things the test server cannot show: Gmail labels, real sender verification ("Always load images"
needs a provider's authentication header), and one-click unsubscribe over https (the demo
newsletters unsubscribe by email instead).

## 4. Before it goes on the site

- Watch the whole video once at full size and check that nothing of yours is visible: no real
  address, no other app's window, no notification, no menu bar.
- Check the Network Activity shot lists only `127.0.0.1`. That is correct for a test server, and it
  is fine to show; say so in a caption if it looks odd ("recorded against a local test server").
- Export H.264 MP4, no audio, 30 fps, about 1600 px wide, under 4 MB if possible. A WebM copy is optional.
- Export one still frame (shot 1) as the poster image.
- Hand over the files; they go in `web/public/demo/` and replace the animated drawing in
  `web/components/AppMock.tsx` with a muted, looping, inline `<video>`. The animated drawing stays
  as the fallback for "reduce motion".
