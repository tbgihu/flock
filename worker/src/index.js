/**
 * Flock's worker: where your Macs meet. It serves one set of Macs, those that share one secret: the room it was
 * uploaded with (`ROOM`, set by the Mac that set up the server, from the start), and refuses every other. Each of
 * them holds one WebSocket to its Durable Object, and through it:
 *
 * - sends its samples, as binary frames, which the object passes to every other Mac connected. A Mac sends while
 *   another Mac is connected, so whatever a Mac shows is there at once;
 * - reads and changes the shared records: each Mac's name, short name and color, and the flocks. The object keeps
 *   them in its SQLite storage and changes one only at the revision after the one it holds (`put`), so two Macs that
 *   change the same record at once can't overwrite each other: the second hears `conflict` and tries again.
 *
 *   GET /v2/rooms/<room>   a WebSocket upgrade, with `Authorization: Bearer <token>` and `Flock-Mac: <id>`
 *
 * Samples and records are sealed on the Mac with a key that never leaves your Macs: the worker passes and keeps
 * bytes it can't read. The token and the room both come from the same secret (Sources/Core/JoinKey.swift): the
 * room is the first 16 bytes of the token's SHA-256, in hex, so the worker checks a connection without storing
 * anything, and turns an unauthorised one away before it reaches the object. A worker uploaded with no room refuses
 * every Mac.
 *
 * The object remembers the room it keeps things for. Uploaded with another room, as when your server is set up
 * again from the start, it deletes all it kept for the old one before it lets the new one in.
 *
 * Each Mac's latest sample lives on its socket (`serializeAttachment`), never on disk, so a Mac that connects gets
 * every other Mac's at once. Protocol pings are answered by the runtime without waking the object, so idle
 * connections cost nothing. Text frames are the JSON objects of Sources/Core/Message.swift.
 *
 * An updated server reaches the object late: Cloudflare lets a running object finish on its old code for up to five
 * minutes, and one that hibernated takes up the new code with its sockets still open. So the object greets every
 * socket greeted by older code again when it starts (`greet`), and every Mac learns at once what it now speaks.
 *
 * The object cleans up after itself: when the last Mac leaves, it sets an alarm, which a Mac connecting again
 * clears, and if no Mac has connected by then, it deletes everything it keeps. The last of your Macs to choose
 * Disconnect has it do so at once (`erase`).
 *
 * Plain JavaScript, type-checked with JSDoc (`npm run check`): Flock uploads these very files to your Cloudflare
 * account when it sets up or updates your server, so there is nothing to build.
 */
import { DurableObject } from "cloudflare:workers";
import { BASE64URL, ID, IDLE, MAX_MACS, MAX_RECORD, MAX_RECORDS, MAX_SAMPLE, MAX_TEXT, MIN_SAMPLE, OLDEST, PATH, PROTOCOL, roomOf, SERVER, TOKEN } from "./rules.js";

/**
 * What each socket carries through hibernation: its Mac's id, its Mac's latest sample, and the protocol it was
 * greeted in.
 * @typedef {{ mac: string, last: ArrayBuffer | null, protocol?: number }} Attachment
 */

/** @typedef {{ id: string, rev: number, data: string | null }} WireRecord */

export default /** @satisfies {ExportedHandler<Env>} */ ({
  /**
   * @param {Request} request
   * @param {Env} env
   * @returns {Promise<Response>}
   */
  async fetch(request, env) {
    const room = PATH.exec(new URL(request.url).pathname)?.[1];
    if (room === undefined) return new Response("Not found", { status: 404 });
    if (request.method !== "GET" || request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("Expected a WebSocket upgrade", { status: 426, headers: { Upgrade: "websocket" } });
    }
    const token = TOKEN.exec(request.headers.get("Authorization") ?? "")?.[1];
    if (token === undefined || (await roomOf(token)) !== room || room !== env.ROOM) {
      return new Response("Forbidden", { status: 403 });
    }
    if (!ID.test(request.headers.get("Flock-Mac") ?? "")) return new Response("No Mac id", { status: 400 });
    return env.ROOMS.getByName(SERVER).fetch(request);
  },
});

/** @extends {DurableObject<Env>} */
export class Room extends DurableObject {
  /**
   * @param {DurableObjectState} ctx
   * @param {Env} env
   */
  constructor(ctx, env) {
    super(ctx, env);
    this.setUp();
    for (const socket of this.open()) if (attachment(socket).protocol !== PROTOCOL) this.greet(socket);
  }

  /** @private */
  setUp() {
    this.ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, rev INTEGER NOT NULL, data TEXT NOT NULL)");
  }

  /**
   * @param {Request} request
   * @returns {Promise<Response>}
   */
  async fetch(request) {
    const room = /** @type {string} */ (PATH.exec(new URL(request.url).pathname)?.[1]);
    if (this.ctx.storage.kv.get("room") !== room) {
      for (const socket of this.open()) socket.close(1000, "Started over");
      await this.ctx.storage.deleteAll();
      this.setUp();
      this.ctx.storage.kv.put("room", room);
    }
    const mac = /** @type {string} */ (request.headers.get("Flock-Mac"));
    // A Mac that connects again replaces its old socket, which may not have closed yet.
    for (const socket of this.open()) if (attachment(socket).mac === mac) socket.close(1000, "Replaced");
    if (this.open().length >= MAX_MACS) return new Response("Too many Macs", { status: 429 });
    await this.ctx.storage.deleteAlarm();
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment(/** @satisfies {Attachment} */ ({ mac, last: null }));
    this.greet(server);
    for (const other of this.open()) {
      const { last } = attachment(other);
      if (other !== server && last) server.send(last);
    }
    this.changed();
    return new Response(null, { status: 101, webSocket: client });
  }

  /**
   * Tells a Mac every record and the protocol spoken, and notes on its socket that it was.
   * @param {WebSocket} socket
   */
  greet(socket) {
    const records = this.ctx.storage.sql.exec("SELECT id, rev, data FROM records").toArray();
    socket.send(JSON.stringify({ records, version: PROTOCOL, oldest: OLDEST }));
    socket.serializeAttachment(/** @satisfies {Attachment} */ ({ ...attachment(socket), protocol: PROTOCOL }));
  }

  /**
   * @param {WebSocket} socket
   * @param {string | ArrayBuffer} message
   * @returns {Promise<void>}
   */
  async webSocketMessage(socket, message) {
    if (typeof message !== "string") return this.sample(socket, message);
    if (message.length > MAX_TEXT) return socket.close(1009, "Message size");
    /** @type {unknown} */
    let parsed;
    try {
      parsed = JSON.parse(message);
    } catch {
      return socket.close(1003, "Not JSON");
    }
    const { put, erase } = /** @type {{ put?: unknown, erase?: unknown }} */ (parsed ?? {});
    if (put !== undefined) return this.put(socket, put);
    if (erase === true) return this.erase(socket);
    socket.close(1003, "Unknown message");
  }

  /** @returns {Promise<void>} */
  async webSocketClose() {
    await this.left();
  }

  /** @returns {Promise<void>} */
  async webSocketError() {
    await this.left();
  }

  /**
   * No Mac has connected since the last one left: everything goes, and the object is as new.
   * @returns {Promise<void>}
   */
  async alarm() {
    if (this.open().length > 0) return;
    await this.ctx.storage.deleteAll();
    this.setUp();
  }

  /**
   * A Mac's sample: kept as its latest, and passed to every other Mac.
   * @private
   * @param {WebSocket} socket
   * @param {ArrayBuffer} frame
   */
  sample(socket, frame) {
    if (frame.byteLength < MIN_SAMPLE || frame.byteLength > MAX_SAMPLE) return socket.close(1009, "Sample size");
    socket.serializeAttachment(/** @satisfies {Attachment} */ ({ ...attachment(socket), last: frame }));
    for (const other of this.open()) if (other !== socket) other.send(frame);
  }

  /**
   * A record changed by a Mac: kept, and told to every Mac, when it is at the revision after the one kept.
   * @private
   * @param {WebSocket} socket
   * @param {unknown} put
   */
  put(socket, put) {
    const { id, rev, data } = /** @type {Partial<WireRecord>} */ (put ?? {});
    if (typeof id !== "string" || !ID.test(id) || typeof rev !== "number" || !Number.isInteger(rev) || rev <= 0 ||
      !(data === null || (typeof data === "string" && BASE64URL.test(data)))) return socket.close(1003, "Bad put");
    if (data !== null && data.length > MAX_RECORD) return socket.send(JSON.stringify({ refused: "tooLarge" }));
    const sql = this.ctx.storage.sql;
    const kept = /** @type {{ rev: number, data: string } | undefined} */ (sql.exec("SELECT rev, data FROM records WHERE id = ?", id).toArray()[0]);
    if (rev !== (kept?.rev ?? 0) + 1) {
      return socket.send(JSON.stringify({ conflict: { id, rev: kept?.rev ?? 0, data: kept?.data ?? null } }));
    }
    if (data === null) {
      sql.exec("DELETE FROM records WHERE id = ?", id);
    } else if (kept) {
      sql.exec("UPDATE records SET rev = ?, data = ? WHERE id = ?", rev, data, id);
    } else {
      const count = /** @type {number} */ (sql.exec("SELECT COUNT(*) AS count FROM records").one().count);
      if (count >= MAX_RECORDS) {
        return socket.send(JSON.stringify({ refused: "full" }));
      }
      sql.exec("INSERT INTO records (id, rev, data) VALUES (?, ?, ?)", id, rev, data);
    }
    const text = JSON.stringify({ record: { id, rev, data } });
    for (const other of this.open()) other.send(text);
  }

  /**
   * The last of your Macs leaves: everything goes at once, unless another Mac is connected after all.
   * @private
   * @param {WebSocket} socket
   * @returns {Promise<void>}
   */
  async erase(socket) {
    if (this.open().some((other) => other !== socket)) return;
    await this.ctx.storage.deleteAll();
    this.setUp();
    socket.close(1000, "Erased");
  }

  /**
   * A Mac left: the others hear who is online, and once none is, the alarm is set.
   * @private
   * @returns {Promise<void>}
   */
  async left() {
    this.changed();
    if (this.open().length === 0) await this.ctx.storage.setAlarm(Date.now() + IDLE);
  }

  /**
   * Every Mac hears who is online.
   * @private
   */
  changed() {
    const sockets = this.open();
    const text = JSON.stringify({ online: [...new Set(sockets.map((socket) => attachment(socket).mac))] });
    for (const socket of sockets) socket.send(text);
  }

  /**
   * The sockets still open. A closing one stays in `getWebSockets` until its handler returns.
   * @private
   * @returns {WebSocket[]}
   */
  open() {
    return this.ctx.getWebSockets().filter((socket) => socket.readyState === WebSocket.OPEN);
  }
}

/**
 * @param {WebSocket} socket
 * @returns {Attachment}
 */
function attachment(socket) {
  return /** @type {Attachment} */ (socket.deserializeAttachment());
}
