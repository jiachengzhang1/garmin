---
name: connectiq-beta-release
description: Ship a new build of a watch app in this repo to the owner's Forerunner as a private Connect IQ beta. Build the .iq, upload it on the Connect IQ developer dashboard in the owner's Chrome, add it to the watch, and check that the store really serves the new version. Use when the owner asks to upload, release, publish or install a new watch build, or to "download" the app to the watch.
---

# Connect IQ beta release (watch app → owner's watch)

The watch app is installed as a **private beta app** on the Connect IQ store (only the owner can
see it). There is no sideloading: a sideloaded `.prg` can't get phone settings and has its own
storage. Every new watch build goes through these steps.

The app's store links and IDs are in the user's private memory (`connectiq-beta-app`), not in
this public repo. Without them, start at <https://apps.garmin.com/developer/dashboard> and open
the app from **Uploaded Apps**.

## 1. Build

```bash
make -C tesla-remote/watch release      # -> tesla-remote/watch/bin/TeslaRemote.iq
ls -la tesla-remote/watch/bin/TeslaRemote.iq   # check the date: must be after the last change
```

Run `make check` (or at least `scripts/check.sh secrets tesla-watch`) and commit first. Pick the
next version (e.g. 0.7.2). It must be higher than the dashboard's "Latest app version". Add a
CHANGELOG entry with that number.

## 2. Upload (owner's Chrome: the `mcp__claude-in-chrome__*` tools)

The owner is already signed in to Garmin there. Uploading is publishing to their account, so do
it only when they asked for the upload in chat.

1. Open the app page (from memory, or dashboard → Uploaded Apps → the app) → **Upload New Version**.
   The URL becomes `…/developer/<dev id>/apps/<store app id>/update`.
2. `find` the hidden **file-input "File Path"** and use `file_upload` with the absolute path of
   the `.iq` (never click "Choose file": it opens a native picker you can't drive).
3. `form_input` **App Version** = the new version. Under it the page shows "(Latest app version: x)".
4. Click **Upload and publish**. "Your file is being validated…" takes about 5–10 s.
5. Step 2, **Edit App Details**: a green box must show *Status: Verified, Signature: Verified,
   Version: <new>, Compatible Devices: Forerunner® 970*. Leave the details as they are,
   `scroll_to` the **Submit** button at the bottom, and click it. It returns to the app page.
6. Check: reopen `…/update`; "(Latest app version: <new>)" means the upload went through. Then
   navigate away (don't leave a blank upload form open).

## 3. Put it on the watch

On the app page, **Download** does not download a file: it opens **"Add To Device"** with the
watch preselected (e.g. *Forerunner 970 (S/N …)*).

1. Click **Download** → **Confirm Device** → a **Permissions** dialog lists what the app declares
   (internet, Bluetooth Low Energy) → **Allow**. The dialog closes without a message.
2. The owner syncs the watch: Garmin Connect → the watch → **Sync**, or Connect IQ Store app →
   My Device → the app → **Update**.

## 4. Check that the store serves the new version (it lags!)

The upload page knows the new version at once, but the **store** (what phones and watches get)
can lag from minutes to an hour. Until then, syncing or "Add To Device" installs the **old**
version. Seen 2026-11-30: 0.7.2 took about 25 minutes to replace 0.7.1 (`Internal: 3` → `Internal: 4`).

- The app page's **Additional Information → Version** (e.g. `0.7.1 (Internal: 3)`) is what
  devices get. `find` "Version text under Additional Information"; the page needs ~3 s to render.
- The public API (`/api/appsLibraryExternalServices/api/asw/apps/<id>`) answers
  "not approved" for beta apps, so use the page.
- When the page shows the new version, have the owner sync again.
- On the watch: compare something visible that changed in this build (a new menu item or text),
  and tell the owner exactly what to look for.

## Gotchas

- A beta app can't be made public. Publishing for others needs a new app ID in `manifest.xml`.
- Don't uninstall to force an update: it wipes the app's storage (server pairing, Bluetooth key),
  and the watch must be paired again (`make admin ARGS=pair`).
- Long waits: Chrome's `computer` `wait` takes at most 10 s and foreground `sleep` is blocked. Don't
  spin. Tell the owner the store is still processing and check again when they ask.
