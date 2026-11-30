# Perdura Clips

A macOS menu bar app for two people to hand each other things fast. Drop or paste files,
folders, screenshots, images, notes and links; they land in a shared folder you both sync
(a SharePoint or OneDrive folder). Each of you sees a newest-first list, gets a notification
when the other sends something, and clicks to open it. Links open straight in the browser.

There's no server and no sign-in: the app only reads and writes the synced folder on your Mac,
and OneDrive does the rest. Every clip is a plain file, named so it reads fine in Finder and on
the web:

    2026-11-30 120533 [Sam] Screenshot.png
    2026-11-30 120601 [Alex] Note - can you look at this.txt
    2026-11-30 120644 [Alex] Link - example.com.webloc

## Install

1. Download [Perdura-Clips.zip](https://github.com/startrisk-com/perdura-clips/releases/latest/download/Perdura-Clips.zip),
   unzip, and move **Perdura Clips.app** to Applications. It's signed and notarised; macOS 13+,
   Apple Silicon and Intel.
2. Sync the shared folder: in SharePoint/OneDrive on the web, open the folder (named **Clips**)
   and click **Add shortcut to My files** or **Sync**.
3. Open the app. Settings come up first: your name and the Clips folder (found automatically
   once it's synced). Allow notifications when asked.

It updates itself from this repo's releases (checks daily; Settings › Check now).

## Use

- Drop onto the menu bar icon or the open window.
- ⌘V in the window sends whatever is copied: Finder files, a screenshot, an image, text, a link.
- ⌃⌥⌘C anywhere sends the clipboard without opening anything.
- Type a note or a link in the box and press Return.
- Click an item to open it; hover or right-click to copy, show in Finder or trash; drag items out.
- The number next to the icon counts new clips from the other person. Right-click the icon for
  the menu.

## Develop

    swift test
    scripts/build.sh      # build/Perdura Clips.app, for trying out (doesn't self-update)
    scripts/release.sh    # signed, notarised universal build, published as a GitHub release

To release: bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`,
then run `scripts/release.sh` (needs a Developer ID certificate, a `perdura` notarytool profile,
and `gh`). Installed copies pick it up within a day.

The updater (`Sources/PerduraClips/Updater.swift`) asks GitHub for the latest release, downloads
`Perdura-Clips-<version>.zip`, and installs it only if it's signed by the same Developer ID as
the running copy and notarised by Apple, then relaunches.
