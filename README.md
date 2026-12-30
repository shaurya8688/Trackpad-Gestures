# Trackpad Gestures

Slide, tap and draw on the Mac trackpad to control volume, music, screenshots and more. Free.

Download: https://shaurya8688.github.io/Trackpad-Gestures/

## Send an update to everyone

    ./release.sh 1.6 "What is new, in one line"

GitHub builds the app, tests it on a Mac and puts it on the website. If a test fails, nothing is published.
Every installed copy then shows **Update to 1.6**.

## One-time setup

1. Settings → Pages → Source: **GitHub Actions**.
2. Settings → Secrets and variables → Actions → New repository secret. Name: `SIGNING_KEY`. Value: the text in `signing-key.txt`.

Keep `signing-key.txt` somewhere safe and private. Installed copies only accept updates signed with it, so
if it is lost, everyone must download the app again by hand.

## Files

- `app/` the app, `site/` the website, `scripts/` building and testing
- `web/scene.js` is the 3D laptop on the website. After changing it, run `web/build.sh`
- `VERSION` and `NOTES.txt` are what the Update button shows
