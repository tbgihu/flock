/**
 * What the worker accepts, and how a token opens a room: kept apart from index.js, whose every export the runtime
 * takes for an entry point.
 */

/** The name of the one Durable Object a server keeps everything in. */
export const SERVER = "server";
/** The path of a room's socket: 32 lowercase hex digits. */
export const PATH = /^\/v2\/rooms\/([0-9a-f]{32})$/;
/** A token: 32 bytes in unpadded base64url. */
export const TOKEN = /^Bearer ([A-Za-z0-9_-]{43})$/;
/** A Mac's or a record's id: 32 lowercase hex digits. */
export const ID = /^[0-9a-f]{32}$/;
/** Base64url, as sealed records travel. */
export const BASE64URL = /^[A-Za-z0-9_-]*$/;
/** A sealed sample: a 12-byte nonce and 16-byte tag around at most half a kilobyte. */
export const MIN_SAMPLE = 28;
export const MAX_SAMPLE = 512 + MIN_SAMPLE;
/** A sealed record: at most four kilobytes and the same nonce and tag, in base64url. */
export const MAX_RECORD = Math.ceil(((4096 + 28) * 4) / 3);
/** A text frame. */
export const MAX_TEXT = 16 * 1024;
/** Macs connected at once. */
export const MAX_MACS = 32;
/** Records kept: Macs and flocks together. */
export const MAX_RECORDS = 128;
/** How long the object keeps your records after the last Mac left: 90 days, long enough for every Mac to be off
 * through a long holiday, after which it deletes them and is as new. */
export const IDLE = 90 * 24 * 60 * 60 * 1000;
/** The protocol this worker speaks, told to every Mac on connecting. Raised with `ServerProtocol.latest`
 * (Sources/Core/Message.swift) whenever the worker changes. */
export const PROTOCOL = 1;
/** The oldest protocol a Mac may speak to it, also told: this one and the one before, so Macs keep working
 * together while they update one by one. */
export const OLDEST = Math.max(1, PROTOCOL - 1);

/**
 * The room a token opens: the first 16 bytes of its SHA-256, in hex.
 * @param {string} token
 * @returns {Promise<string>}
 */
export async function roomOf(token) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  return [...new Uint8Array(digest, 0, 16)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}
