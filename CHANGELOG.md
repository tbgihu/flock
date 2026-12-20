# Changelog

All notable changes to Flock are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Flock uses [Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-12-20

### Added

- Live CPU, GPU, memory and power draw of your Macs, every 5 seconds while two or more are on, in the menu bar and
  a Liquid Glass panel that shows each Mac's stats two by two and each flock's totals.
- Flocks: named groups of your Macs, each in a color of its own and drawn with a sheep in it, made, renamed and
  filled on any Mac and shown flock by flock in the panel. A Mac can be in several flocks, or in none.
- A name, a short name of up to 4 characters, or none, and a color for each Mac, the same on every Mac, edited on
  any Mac. Colors include Default, black or white with the menu bar.
- A menu bar of light, stacked values, two to a place and one on its own larger, each Mac's marked with its short
  name set upright in its color once more than this Mac is shown, and each flock as a thin rim in its color.
- Per Mac: whether it shares its stats, and which; which stats of each Mac its menu bar shows; which flocks show their
  totals in its menu bar instead of their Macs; and the order of Macs and flocks, by dragging.
- A server on your own Cloudflare account, with end-to-end encryption under your Macs' key, serving your Macs
  alone from its first moment. Your first Mac sets it up with an API token, and any Mac with a token keeps it up
  to date by your Updates setting; a Mac that disconnects hands its token, sealed, to one that stays. Every other
  Mac joins with the join code from Show Join Code. The server forgets everything after 90 days
  without a Mac, or when the last Mac disconnects.
- Updates, Automatically, Download Only or Manually, for Flock and your
  server alike; Macs on the Flock before keep working with the newer ones while they update, and a reminder after
  two weeks of an update waiting.
- A disk image for each release, to drag to Applications, with a `SHA256SUMS` file signed with the publisher's SSH
  key. A copy installed from it updates itself from GitHub releases, in place, and never to an older version.
- One place for Flock, `/Applications/Flock.app`, for the disk image and `make install` alike (in `~/Applications`
  only where an account can't write to `/Applications`), where no copy is replaced with an older one unasked; a copy
  in `~/Applications` moves there by itself; opened from the disk image, Flock offers Move to Applications. One copy
  is kept, with one login item, and your data stays.
- One kind installed at a time, the release or a build from source, recorded with the app and shown in Settings as
  **Installed from**. `make install` replaces a release only with `make install SWITCH=1`, and a release opened over
  a build from source asks once, **Switch to Release** or **Keep Source Build**
  ([One copy at a time](https://github.com/tbgihu/flock#one-copy-at-a-time)).
- A guided sheet for approving the login item in System Settings: step by step, a button to the exact pane, Flock's
  icon to drag into the list, and it closes by itself once Flock is allowed.
- Names in every color, and warning and error text, that read at WCAG AA contrast in light and dark mode.
- Updates install only what the publisher signed, checked against keys pinned at install: a release's checksums for
  a copy from the disk image, every new commit for one built from source. Anything else is refused with "Update not
  installed: not signed by a trusted key".
