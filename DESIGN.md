# Flock design

How your Macs share their readings, and why nothing between them can read one. The [README](README.md) is the guide
to using it; [SECURITY.md](SECURITY.md) lists what it reads, keeps and trusts.

## The parts

- **The app**, one per Mac: it samples the Mac, seals what it shares, and shows every Mac's latest reading.
- **The worker**, on your own Cloudflare account: it passes each sealed report to your other Macs and keeps the sealed
  records of their names, colors and flocks. It serves one set of Macs, the room it was uploaded with.

`Sources/Core` is the logic without a window (sampling, sealing, the roster, the update policy), tested in `Tests/`.
`Sources/App` is AppKit. `Model` ties the two together; the menu bar, the panel and Settings only show it.
`worker/src` is uploaded as it is, with no build step.

## Sampling

A Mac reads itself every 5 seconds, and only while a value is wanted: another Mac is connected, the menu bar shows this
Mac, or the panel is open. It reads the kernel's CPU ticks and memory counters, the GPU's statistics in the I/O Registry
and the SMC's `PSTR` sensor for power. None needs a privilege, and only the metrics wanted are read.

## Joining and sealing

A join code holds your worker's address and a secret of 32 random bytes, made by the Mac that started. Two things come
from the secret, each by HKDF-SHA256 with a label of its own:

- **The token**, which a Mac shows the worker. The first 16 bytes of its SHA-256 name the room, so the worker checks one
  against the other and stores neither.
- **The sealing key.** Every report and record is sealed with ChaCha20-Poly1305. The worker never gets this key, so it
  can't read what it passes on, and your Macs accept nothing it could forge or alter.

Anyone with the join code can write a record, so a record alone doesn't prove which Mac it is from. Each Mac has a
signing key of its own, which your other Macs pin the first time they see it. That is what a Cloudflare token is handed
over with when the Mac that keeps it leaves: sealed to one Mac's key, signed by another's.

## The connection

One WebSocket per Mac, closed before it sleeps. A failed connection is tried again after a delay that doubles from 1
second to a minute, with jitter, and at once when the network returns or the Mac wakes. A refused code is tried every 10
minutes. The worker's object sleeps between messages, and its runtime answers pings without waking it.

A report that is no newer than the last one is a replay and is dropped. A reading counts as live for three sampling
intervals, by the clock of the Mac that received it. After that it is faded and its values are not shown.

The worker takes at most 32 Macs and 128 records, and deletes the records 90 days after the last Mac left. It speaks
its own protocol version and the one before, so Macs keep working together while they update one by one.

## Updates

A copy from the disk image installs a newer release whose `SHA256SUMS` is signed by a pinned key; one built from source
installs commits signed by such a key. In Automatically mode each update is tried once by itself: if Flock is still the
old version afterwards, it waits for you to click.
