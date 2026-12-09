import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env, exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/index.js";
import { IDLE, MAX_MACS, MAX_RECORD, MAX_RECORDS, MAX_SAMPLE, MIN_SAMPLE, OLDEST, PROTOCOL, roomOf, SERVER } from "../src/rules.js";

/** A token as the app makes one: 32 bytes in unpadded base64url. */
function token(seed: number): string {
  return btoa(String.fromCharCode(...new Uint8Array(32).fill(seed))).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

/** A Mac's or a record's id. */
function id(seed: number): string {
  return seed.toString(16).padStart(32, "0");
}

/** A sample of `size` bytes, each `fill`. */
function sample(size: number, fill: number): ArrayBuffer {
  return new Uint8Array(size).fill(fill).buffer;
}

/** A connected Mac: its socket, and everything it has received, in order. */
interface Mac {
  id: string;
  socket: WebSocket;
  received: (string | ArrayBuffer)[];
}

/** A request as the runtime hands it to the worker. */
type Incoming = Parameters<typeof worker.fetch>[0];

/** Connects to a server uploaded for the room of `served`, by default the secret's own. */
async function connect(secret: string, mac?: string, room?: string, served?: string): Promise<Response> {
  const headers: Record<string, string> = { Upgrade: "websocket", Authorization: `Bearer ${secret}` };
  if (mac !== undefined) headers["Flock-Mac"] = mac;
  const request = new Request(`https://flock.test/v2/rooms/${room ?? (await roomOf(secret))}`, { headers });
  return worker.fetch(request as Incoming, { ...env, ROOM: await roomOf(served ?? secret) });
}

async function join(secret: string, mac: string): Promise<Mac> {
  const response = await connect(secret, mac);
  expect(response.status).toBe(101);
  const socket = response.webSocket!;
  const joined: Mac = { id: mac, socket, received: [] };
  socket.binaryType = "arraybuffer";
  socket.addEventListener("message", (event) => {
    joined.received.push(event.data);
  });
  socket.accept();
  return joined;
}

/** Waits until `check` holds, for at most a second. */
async function until(check: () => boolean): Promise<void> {
  for (let tries = 0; tries < 100 && !check(); tries++) await new Promise((done) => setTimeout(done, 10));
  expect(check()).toBe(true);
}

/** A moment for anything still on its way to arrive. */
const settle = () => new Promise((done) => setTimeout(done, 50));

const samples = (mac: Mac) => mac.received.filter((data) => typeof data !== "string") as ArrayBuffer[];
const texts = (mac: Mac): any[] => mac.received.filter((data) => typeof data === "string").map((text) => JSON.parse(text as string));
const last = (mac: Mac, field: string) => texts(mac).filter((message) => field in message).at(-1)?.[field];
const send = (mac: Mac, message: object) => mac.socket.send(JSON.stringify(message));
const close = (...macs: Mac[]) => macs.forEach((mac) => mac.socket.close(1000, "done"));

describe("the Worker", () => {
  it("refuses anything but a room's path", async () => {
    expect((await exports.default.fetch("https://flock.test/")).status).toBe(404);
    expect((await exports.default.fetch("https://flock.test/v1/flocks/" + id(1))).status).toBe(404);
  });

  it("refuses a request that isn't a WebSocket upgrade", async () => {
    expect((await exports.default.fetch(`https://flock.test/v2/rooms/${await roomOf(token(1))}`)).status).toBe(426);
  });

  it("refuses a token that doesn't open the room, and a Mac without an id", async () => {
    expect((await connect(token(2), id(1), await roomOf(token(3)), token(3))).status).toBe(403);
    expect((await connect(token(2))).status).toBe(400);
    expect((await connect(token(2), "not an id")).status).toBe(400);
  });
});

describe("samples", () => {
  it("go to every other Mac connected", async () => {
    const secret = token(10);
    const [a, b, c] = [await join(secret, id(1)), await join(secret, id(2)), await join(secret, id(3))];
    await until(() => last(a, "online")?.length === 3);
    b.socket.send(sample(40, 7));
    await until(() => samples(a).length === 1 && samples(c).length === 1);
    await settle();
    expect(samples(b)).toHaveLength(0);
    close(a, b, c);
  });

  it("give a Mac that connects every other Mac's latest at once", async () => {
    const secret = token(11);
    const a = await join(secret, id(1));
    a.socket.send(sample(40, 1));
    a.socket.send(sample(40, 2));
    await settle();
    const b = await join(secret, id(2));
    await until(() => samples(b).length === 1);
    expect(new Uint8Array(samples(b)[0]!)).toEqual(new Uint8Array(40).fill(2));
    close(a, b);
  });


});

describe("records", () => {
  const put = (mac: Mac, rev: number, data: string | null, record = id(99)) => send(mac, { put: { id: record, rev, data } });

  it("are kept at the next revision, told to every Mac, and given to a Mac that connects", async () => {
    const secret = token(20);
    const [a, b] = [await join(secret, id(1)), await join(secret, id(2))];
    await until(() => last(a, "records") !== undefined);
    expect(last(a, "records")).toEqual([]);
    expect(last(a, "version")).toBe(PROTOCOL);
    expect(last(a, "oldest")).toBe(OLDEST);
    expect(OLDEST === PROTOCOL || OLDEST === PROTOCOL - 1).toBe(true);
    put(a, 1, "AAAA");
    await until(() => last(b, "record")?.rev === 1 && last(a, "record")?.rev === 1);
    put(b, 1, "BBBB");
    await until(() => last(b, "conflict") !== undefined);
    expect(last(b, "conflict")).toEqual({ id: id(99), rev: 1, data: "AAAA" });
    put(b, 2, "BBBB");
    await until(() => last(a, "record")?.data === "BBBB");
    const c = await join(secret, id(3));
    await until(() => last(c, "records") !== undefined);
    expect(last(c, "records")).toEqual([{ id: id(99), rev: 2, data: "BBBB" }]);
    put(c, 3, null);
    await until(() => last(a, "record")?.data === null);
    put(c, 3, "CCCC");
    await until(() => last(c, "conflict")?.rev === 0);
    expect(last(c, "conflict")).toEqual({ id: id(99), rev: 0, data: null });
    close(a, b, c);
  });

  it("wait for a Mac that is away, as a token handed to it does, until it takes them", async () => {
    const secret = token(25);
    const a = await join(secret, id(1));
    await until(() => last(a, "records") !== undefined);
    put(a, 1, "SEALED-FOR-B", id(77));
    await until(() => last(a, "record")?.rev === 1);
    close(a);
    await settle();
    const b = await join(secret, id(2));
    await until(() => last(b, "records") !== undefined);
    expect(last(b, "records")).toEqual([{ id: id(77), rev: 1, data: "SEALED-FOR-B" }]);
    put(b, 2, null, id(77));
    await until(() => last(b, "record")?.data === null);
    const c = await join(secret, id(3));
    await until(() => last(c, "records") !== undefined);
    expect(last(c, "records")).toEqual([]);
    close(b, c);
  });

  it("are told again to a Mac greeted by older code, as when the server was updated under it", async () => {
    const secret = token(22);
    const a = await join(secret, id(1));
    await until(() => last(a, "records") !== undefined);
    await runInDurableObject(server(), (room, state) => {
      for (const socket of state.getWebSockets()) socket.serializeAttachment({ ...socket.deserializeAttachment(), protocol: PROTOCOL - 1 });
      new (room.constructor as any)(state, env);   // the object starting on the new code
    });
    await until(() => texts(a).filter((message) => "records" in message).length === 2);
    expect(last(a, "version")).toBe(PROTOCOL);
    close(a);
  });

  it("are refused, by a word Flock puts in its own, when too many or too large", async () => {
    const secret = token(21);
    const a = await join(secret, id(1));
    put(a, 1, "A".repeat(MAX_RECORD + 1));
    await until(() => last(a, "refused") === "tooLarge");
    for (let index = 0; index < MAX_RECORDS; index++) put(a, 1, "AA", id(1000 + index));
    await until(() => texts(a).filter((message) => "record" in message).length === MAX_RECORDS);
    put(a, 1, "AA", id(5000));
    await until(() => last(a, "refused") === "full");
    close(a);
  });
});

describe("a room", () => {
  it("closes a Mac that sends something it can't read, or a sample of the wrong size", async () => {
    const secret = token(30);
    for (const bad of ["hello", "{}", JSON.stringify({ want: { x: 1 } }), JSON.stringify({ erase: 1 }), JSON.stringify({ put: { id: id(1), rev: 0, data: null } }),
      sample(MIN_SAMPLE - 1, 0), sample(MAX_SAMPLE + 1, 0)]) {
      const mac = await join(secret, id(1));
      const closed = new Promise<number>((done) => mac.socket.addEventListener("close", (event) => done(event.code)));
      mac.socket.send(bad);
      expect(await closed).toBe(typeof bad === "string" ? 1003 : 1009);
    }
  });

  it("replaces a Mac's old socket, and turns away a Mac past the limit", async () => {
    const secret = token(31);
    const first = await join(secret, id(1));
    const closed = new Promise<number>((done) => first.socket.addEventListener("close", (event) => done(event.code)));
    const again = await join(secret, id(1));
    expect(await closed).toBe(1000);
    const macs = [again];
    for (let index = 2; index <= MAX_MACS; index++) macs.push(await join(secret, id(index)));
    expect((await connect(secret, id(500))).status).toBe(429);
    close(...macs);
  });
});

const server = () => env.ROOMS.getByName(SERVER);
const records = () => runInDurableObject(server(), (_, state) => state.storage.sql.exec("SELECT id FROM records").toArray().length);
const alarm = () => runInDurableObject(server(), (_, state) => state.storage.getAlarm());

describe("a server", () => {
  it("serves only the room it was uploaded with, and no room without one", async () => {
    expect((await connect(token(12), id(1), undefined, token(13))).status).toBe(403);
    const request = new Request(`https://flock.test/v2/rooms/${await roomOf(token(12))}`,
      { headers: { Upgrade: "websocket", Authorization: `Bearer ${token(12)}`, "Flock-Mac": id(1) } });
    expect((await exports.default.fetch(request)).status).toBe(403);
    expect((await worker.fetch(request as Incoming, { ...env, ROOM: "" })).status).toBe(403);
  });

  it("set up again for another room, deletes all it kept and turns the old Macs away", async () => {
    const old = await join(token(14), id(1));
    send(old, { put: { id: id(99), rev: 1, data: "AAAA" } });
    await until(() => last(old, "record") !== undefined);
    const closed = new Promise<number>((done) => old.socket.addEventListener("close", (event) => done(event.code)));
    const fresh = await join(token(15), id(2));
    expect(await closed).toBe(1000);
    await until(() => last(fresh, "records") !== undefined);
    expect(last(fresh, "records")).toEqual([]);
    expect((await connect(token(14), id(1), undefined, token(15))).status).toBe(403);
    close(fresh);
  });
});

describe("cleaning up", () => {
  it("deletes everything once no Mac has connected for a while after the last one left", async () => {
    const secret = token(40);
    const a = await join(secret, id(1));
    send(a, { put: { id: id(99), rev: 1, data: "AAAA" } });
    await until(() => last(a, "record") !== undefined);
    expect(await alarm()).toBeNull();
    close(a);
    for (let tries = 0; tries < 100 && (await alarm()) === null; tries++) await settle();
    expect((await alarm())! - Date.now()).toBeGreaterThan(IDLE - 60_000);
    const b = await join(secret, id(2));
    await until(() => last(b, "records") !== undefined);
    expect(await alarm()).toBeNull();
    close(b);
    for (let tries = 0; tries < 100 && (await alarm()) === null; tries++) await settle();
    expect(await records()).toBe(1);
    expect(await runDurableObjectAlarm(server())).toBe(true);
    expect(await records()).toBe(0);
    const c = await join(secret, id(3));
    await until(() => last(c, "records") !== undefined);
    expect(last(c, "records")).toEqual([]);
    close(c);
  });

  it("deletes everything at once when the last Mac erases, and only then", async () => {
    const secret = token(41);
    const [a, b] = [await join(secret, id(1)), await join(secret, id(2))];
    send(a, { put: { id: id(99), rev: 1, data: "AAAA" } });
    await until(() => last(b, "record") !== undefined);
    send(a, { erase: true });
    await settle();
    expect(await records()).toBe(1);
    close(b);
    await until(() => last(a, "online")?.length === 1);
    const closed = new Promise<number>((done) => a.socket.addEventListener("close", (event) => done(event.code)));
    send(a, { erase: true });
    expect(await closed).toBe(1000);
    expect(await records()).toBe(0);
  });
});
