# Flock

The live CPU, GPU, memory and power draw of all your Macs, in the menu bar of each. Native macOS, no dependencies.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" width="660" alt="The menu bar with Flock's items beside Wi-Fi, the battery and the clock: the Studio flock in a purple rim, with the Mac Studio at 64% CPU and 82% GPU and the Mac mini at 31% CPU and 48% memory, each marked with its short name; the Servers flock's totals in a teal rim, 35% CPU, 31% GPU, 47% memory and 226 W; and this MacBook Pro at 18% CPU and 44% memory. Below it, Flock's panel: Studio with its totals, 48% CPU, 47% GPU, 55% memory and 169 W, over the Mac Studio and the Mac mini; Servers with its totals over the Mac Pro and the Build Server; and the MacBook Pro under Other Macs, marked This Mac. Each Mac shows CPU, GPU, memory and power, with bars, such as the Mac Studio's 71.4 of 128 GB and 148 W; the MacBook Pro's are blue, the others in the menu bar's own color.">
</picture>

Which Mac is busy, which one is idle, and how much power they all draw: Flock puts it next to the clock, on every
Mac you own. Start a render on the Mac Studio and watch it work from the MacBook. See a training run's GPU
at a glance, or a home server that has gone quiet.

- **All your Macs at a glance.** CPU, GPU, memory and power of every Mac, live every 5 seconds, in a menu bar small
  enough to stay there all day.
- **In flocks.** Group your Macs the way you think of them, such as the ones you compute on or the ones running a
  service, each flock in a color of its own. Show a flock's totals instead of its Macs: what the whole rack draws,
  in one number.
- **The full picture on click.** Every Mac, flock by flock, with what each shares and each flock's totals.
- **Never blank.** A Mac that goes to sleep or offline keeps its last values, faded, with how old they are.
- **Private by design.** Your Macs talk through a small server on your own Cloudflare account, free, which Flock sets
  up for you. Everything is end-to-end encrypted with a key the server never sees.
- **Weightless.** One small binary that reads the kernel directly and samples only while something wants a value:
  well under a thousandth of a core.

## Requirements

- macOS 27 or later, on an Apple silicon Mac
- Once, for all your Macs: a free Cloudflare account

## Install

1. **Download.** Open [the latest release](https://github.com/tbgihu/flock/releases/latest) and, under **Assets**,
   click `Flock-<version>.dmg`. It goes to your Downloads folder.
2. **Open the disk image.** Double-click the downloaded file. A window opens with Flock and an Applications folder.
3. **Copy Flock.** Drag Flock onto the Applications folder in that window. Then eject the disk image: click ⏏ next
   to Flock in the sidebar of a Finder window.
4. **Open Flock once.** In your Applications folder, double-click Flock. macOS says **“Flock” Not Opened**, as it
   does the first time for an app from outside the App Store that it hasn't checked itself, with **Done** and **Move
   to Trash**. Click **Done**.
5. **Allow it.** Open **System Settings › Privacy & Security** and scroll down to **Security**, where it says
   **“Flock” was blocked to protect your Mac.** Click **Open Anyway** and confirm with Touch ID or your password.
   macOS asks once more: click **Open Anyway**. Flock opens, and from now on it opens like any other app.
6. **What to expect.** Flock appears in the menu bar, with no Dock icon. macOS may show a notification that Flock
   was added to your login items: it opens at login, which you can turn off in its settings. If macOS holds it for
   your approval, Flock opens a sheet that walks you through it: **Open Login Items Settings** goes to the right
   place in System Settings, and the sheet closes by itself once Flock is allowed. Then set up your server, below.
   Flock asks for no other permission.

If you open Flock straight from the disk image or your Downloads folder, it offers **Move to Applications**: it
copies itself there, checks the copy's signature and opens it.

### Verify the download (optional)

Each release has a `SHA256SUMS` file, signed with the publisher's SSH key, whose public half is in this
repository's `Support/allowed_signers`. In Terminal, in the folder holding the disk image:

```sh
base=https://github.com/tbgihu/flock/releases/latest/download
curl -fL -O $base/SHA256SUMS -O $base/SHA256SUMS.sig
curl -fL https://raw.githubusercontent.com/tbgihu/flock/main/Support/allowed_signers -o allowed_signers
ssh-keygen -Y verify -f allowed_signers -n file -s SHA256SUMS.sig \
  -I "$(ssh-keygen -Y find-principals -f allowed_signers -s SHA256SUMS.sig)" < SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

It says `Good "file" signature`, then `Flock-<version>.dmg: OK`. Anything else: don't open it.

### Build from source

With the Xcode Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/tbgihu/flock && cd flock && make install
```

This builds Flock from source, signs it with a certificate created for this Mac only, and installs it to
`/Applications/Flock.app`, where a copy from the disk image goes too. An administrator account can write there
without `sudo`; on an account that can't, it installs to `~/Applications/Flock.app` instead and says how to have it
in `/Applications`. Keep the folder you cloned: a copy built from it updates from it.

### One copy at a time

Flock lives at `/Applications/Flock.app`, however you install it, and one kind is installed at a time: the release
from the disk image, or a build from source. Switching between them is something you choose, and it leaves one
copy, one login item, and your join code, keys, settings and pinned signing key as they were. Settings says which
kind is installed, as **Installed from a release on GitHub** or **Installed from a source build in** the clone,
next to where updates come from.

- Where a release is installed, `make install` stops, says so and installs nothing. `make install SWITCH=1` switches
  to the build from source: it replaces the release, whatever its version, and updates from the clone from then on.
- A release opened where a build from source is installed (from the disk image, or dragged into Applications) asks
  once: **Switch to Release** or **Keep Source Build**. Switch quits the build from source and takes its place, with
  its login item; Keep quits the release and moves it to the Trash, or leaves it on the disk image when it was opened
  there. The two never run together.
- `make install` replaces the copy there and any other copy (such as `Flock 2.app`, or one in `~/Applications`):
  each goes to the Trash with its login item, and the new one opens at login if one of them did. It never replaces a
  newer build from source with an older one: it says which copy is newer, and installs nothing. Update the clone
  with `git pull` and install again, or run `make install DOWNGRADE=1` to install it anyway.
- A copy in `~/Applications` moves to `/Applications` by itself the next time it opens or updates, and takes its
  login item with it.
- When Flock opens and finds another copy, the one of the kind installed is kept; between copies of one kind, the
  newest, and between copies as new, the one in `/Applications`. The other hands over its login item and goes to the
  Trash, and Flock says so in one sentence. A clone a copy was built from stays where it is. A copy only an
  administrator can remove is named, to drag to the Trash in Finder.

## Set up

Your Macs meet at your own server, a Cloudflare Worker that Flock puts on your Cloudflare account and keeps up to
date. It ships inside Flock: you need no Node, no command line tools and no repository of your own.

1. **A Cloudflare account.** [Sign up](https://dash.cloudflare.com/sign-up) for free, or sign in to the one you
   have.
2. **An API token.** On your first Mac, click Flock in the menu bar, then the gear, and under **Server** click
   **Set Up Server…**, then **Create a Token on Cloudflare…**. Cloudflare opens a new token named "Flock server"
   with the one permission Flock needs, **Account › Workers Scripts › Edit**. If you have several accounts, choose
   one under Account Resources. Click **Continue to summary**, then **Create Token**, and copy the token.
3. **Your server.** Paste the token into **Set Up Server** and click **Set Up**. Flock puts the server on your
   account as the Worker `flock`, at an address such as `https://flock.you.workers.dev`, and connects. A new
   address can take a few minutes to answer: until then Flock says **Setting up your server** and keeps trying.
4. **Your other Macs.** On the first Mac, click **Show Join Code…** and copy the code. On each other Mac, click
   **Join…** and paste it.

The join code is your server's address and your Macs' secret key. Anyone with it can see and change your Macs'
stats, names and flocks, so send it only to your own Macs, as you would a password.

The token stays on the Mac, for server updates, and is in no join code. **Forget Token…** removes it, and you can
delete it in Cloudflare's dashboard at any time.

One server serves one set of Macs. **Set Up Server…** on an account that has one offers to start it over, which
deletes all it keeps; your Macs then join again with the new code.

The free plan is plenty: each sample counts as a twentieth of a request, so with your Macs on all day, 3 Macs come
to about 2,600 requests a day and 5 Macs to about 4,300, of the 100,000 it allows. One Mac alone sends nothing.

## Use

- Click Flock in the menu bar for your Macs, flock by flock, with each flock's totals by its name. Click again,
  press `Esc` or click elsewhere to close it.
- The menu bar shows each chosen stat, Mac by Mac, in the order CPU, GPU, memory, power. Two stats share a place,
  one above the other, and a stat on its own is shown larger. Once it shows more than this Mac, each Mac's stats
  follow its short name in its color. A flock is drawn as a thin rim in its color. Point at it for names.
- The gear opens **Settings**:
  - **This Mac**: whether it shares its stats, and which.
  - **Macs**: **Edit…** a Mac's name, short name (up to 4 characters, or none) and color, the same on every Mac,
    or forget a Mac that is gone. Drag to reorder.
  - **Flocks**: click a flock's sheep for its color, its name to rename it, and its number of Macs to choose them.
    **New Flock…** and **Delete Flock…** act on every Mac. **Totals in Menu Bar** shows the flock's totals in place
    of its Macs. Drag to reorder.
  - **Menu Bar**: which stats of each Mac this menu bar shows. **Separate menu bar items** gives each flock, and each
    Mac in no flock, an item of its own to ⌘-drag.
  - **Server**: the address, **Show Join Code…**, **Disconnect…** and **Forget Token…**, or, before this Mac is
    connected, **Set Up Server…** and **Join…**.
  - **General**: opening at login, and updates.
- CPU is the share of all cores' time spent working, GPU the GPU's utilization, memory what Activity Monitor calls
  Memory Used, and power what the whole Mac draws, as its power controller measures it. A flock's totals average
  CPU and GPU over its Macs and add up their memory and power.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/settings-dark.png">
  <img src="docs/settings-light.png" width="560" alt="Flock's Settings. Macs lists the MacBook Pro, this Mac, the Mac Studio, the Mac mini, the Mac Pro and the Build Server, each with its short name and an Edit button, the MacBook Pro's in blue. Flocks lists Studio and Servers, each with a sheep in its color and 2 Macs, Servers with Totals in Menu Bar on, and a New Flock button. Menu Bar has, for each Mac, checkboxes for CPU, GPU, MEM and PWR, dimmed for the Mac Pro and the Build Server, which are in the totals of Servers, and the Separate menu bar items switch.">
</picture>

## Updates

Flock updates itself, in one of three modes chosen in **Settings › General**: a copy installed from the disk image
from the newest GitHub release, one built from source from the clone it was built from. Settings says which, as
**Updates from signed releases on GitHub** or **Updates from signed commits of** the clone.

- **Automatically** checks every 2 hours, downloads or builds what is new and installs it at once.
- **Download Only** checks and downloads or builds the same way, then installs when you click **Restart to Update**.
- **Manually** checks only when you click **Check for Updates**, then installs when you click **Download and
  Install**.

In a clone, `make update` updates at once.

Every update is checked before any of it is used. A copy from the disk image installs a release only when it is
newer, never an older one, its `SHA256SUMS` is signed by a key of the signers file it pinned on its first update,
and the disk image matches it. A copy built from source installs only commits signed by such a key, pinned by `make
install`. Anything else is refused, and Settings says **Update not installed: not signed by a trusted key**.

Your server updates with Flock. A Mac that keeps a token uploads the newer server its update brings, by the same
setting, and keeps all the server stores; with Manually, click **Install Server Update**. A Mac that disconnects
hands its token, sealed, to another of your Macs. If a Mac with the token is lost, **Forget** it in Settings ›
Macs, and when the server next needs an update, any Mac offers **Install Server Update…**, which asks for a new
token.

Your Macs needn't update at once: a server speaks its own protocol and the one before. A Mac left further behind
says **Update Flock to continue**. An update waiting two weeks for you shows as a dot on Flock's menu bar item.

## Privacy and security

Flock reads its stats from the kernel, the GPU's statistics and the power controller, with no privileges and no
permission prompts. It sends them only to your server, only while another of your Macs is connected, sealed with
ChaCha20-Poly1305 under a key derived from your Macs' secret. Your server lets in only your Macs, from its first
moment. It sees that they connect, a random id for each, and sealed bytes: never a value, a name, a color, a flock
or the key. It keeps no sample on disk, and forgets everything 90 days after your last Mac connected, or at once
when the last Mac disconnects.

Flock talks to nothing else but GitHub for updates (the newest release, or the git remote you cloned from), and
Cloudflare's API, only when you set up or update your server. See [SECURITY.md](SECURITY.md) for the details
and [DESIGN.md](DESIGN.md) for how it works.

## Uninstall

Choose **Disconnect…** in Settings first: a Mac keeping a token hands it to another Mac, and the last Mac clears
your server. Then, for a copy from the disk image, run in Terminal:

```sh
/Applications/Flock.app/Contents/Resources/scripts/uninstall.sh
```

For a copy built from source, in the clone:

```sh
make uninstall
```

deletes Flock, any other copy of it, and everything it stored, this Mac's keys and any API token included, and moves this clone to the
Trash. It lists all of it and asks you to type `uninstall` first. A clone holding work that isn't on GitHub is
kept, and it says what. To remove the server itself, delete the `flock` Worker in the Cloudflare dashboard, and
the API token under your profile's API Tokens.

Both do the same; the one inside the app has no clone to remove.

## License

[Apache License 2.0](LICENSE)
