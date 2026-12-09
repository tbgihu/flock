# Security

Please report a vulnerability privately through
[GitHub's security advisories](https://github.com/tbgihu/flock/security/advisories/new), not in a public issue.
Include what you found, how to reproduce it, and the commit you tested.

## How your Macs are protected

- Your Macs share a secret of 32 random bytes, made by the Mac that started. Every Mac keeps it, in its join code,
  in `~/Library/Application Support/Flock/join`, readable by its user alone.
- From the secret come, by HKDF-SHA256, a token that admits a Mac to your worker and a key that seals every sample
  and every record with ChaCha20-Poly1305. The worker sees the token, the room derived from it, each Mac's random
  id and sealed bytes: never a value, a name, a short name, a color, a flock or the key. Anything altered or made
  without the key is dropped.
- What the worker and Cloudflare do see: each Mac's IP address, when it connects and for how long, how many Macs
  there are, and how often each sends. Flock uploads the worker with Workers Logs off, so Cloudflare keeps no log
  of those requests for you to read.
- Your server lets in only the room Flock uploaded it with, from its first moment: someone who finds or guesses
  its address can't start a set of Macs of their own on it. Setting it up again from the start deletes all it
  kept.
- A record is sealed together with its id and revision, so the worker can't move one to another place. A sample
  older than the last one from the same Mac is dropped, so the worker can't replay old values as new ones. A
  worker that isn't yours, run by whoever controls your Cloudflare account, could still withhold records, or hand
  back an earlier version of a name or a flock: never read or forge one.
- The join code is not in the Keychain. An item made through the Security framework is tied to the exact build of
  a locally signed app, so every update would ask for your password; one made through `/usr/bin/security` is
  readable by any process of your user, as the file is. FileVault encrypts the file at rest.
- A Mac that keeps your server up to date keeps a Cloudflare API token, in
  `~/Library/Application Support/Flock/token`, readable by its user alone, for the same reasons as the join code.
  Flock sends it only to Cloudflare's API, when you set up or update your server, and never in a join code.
  Create it with the one permission Flock asks for, Workers Scripts Edit. That is the least Cloudflare's API allows
  for uploading a Worker, and it is still broad: it can read and replace every Worker on the account, and a Worker
  it uploads can reach the account's storage (KV, R2, D1) through bindings. Keep it as you would a password, or put
  Flock on a Cloudflare account of its own. **Forget Token…** removes it from the Mac; deleting it in Cloudflare's
  dashboard revokes it everywhere.
- **Disconnect…** on a Mac with a token hands it to the Mac you pick, or forgets it. The token goes as a record,
  sealed with your Macs' key and inside it with HPKE (X25519, HKDF-SHA256, ChaCha20-Poly1305) to that Mac's public
  key, bound to its id, and signed by the Mac it is from. Neither your server nor anyone with the join code can open
  it, and a Mac takes a token only signed by one of your Macs it has pinned, so nobody can slip it a token of
  their own; that Mac takes it and deletes the record.
- Each Mac makes two key pairs once, a signing key (Ed25519) and a handover key (X25519), keeps the private keys in
  `~/Library/Application Support/Flock/identity` and `handover` (0600), and puts both public keys in its record,
  signed by its signing key and bound to its id. Your other Macs pin a Mac's signing key the first time they see
  it, and keep it. A token is sealed only to a handover key signed by the pinned key, so someone with the join code
  who rewrites a Mac's record can't have a token handed to them. **Forget** unpins a Mac on the Mac you click it
  on; it is pinned anew when it connects again. A Mac that lost its keys makes new ones, and can be handed a token
  only by Macs where it was forgotten since.
- Anyone with the join code can join your Macs, read what they share, and change names, short names, colors and
  flocks.
  Every Mac holding it is equal. To change it, choose **Disconnect…** on every Mac and start again with
  **Set Up Server…**, which starts your server over.
