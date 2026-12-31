// Runs against a real local Worker and database. `npm test` starts and stops it.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";

const port = 8799;
const base = `http://127.0.0.1:${port}`;
const state = mkdtempSync(join(tmpdir(), "pontil-sync-"));
const wrangler = join(import.meta.dirname, "../node_modules/.bin/wrangler");
const options = { cwd: join(import.meta.dirname, ".."), env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" } };
let server;

before(async () => {
  execFileSync(wrangler, ["d1", "migrations", "apply", "DB", "--local", "--persist-to", state], options);
  server = spawn(wrangler, ["dev", "--port", String(port), "--persist-to", state], { ...options, detached: true, stdio: "ignore" });
  for (let i = 0; i < 100; i++) {
    if (await fetch(`${base}/v1/status`).then((r) => r.ok, () => false)) return;
    await new Promise((resolve) => setTimeout(resolve, 300));
  }
  throw new Error("the server did not start");
});

after(() => {
  if (server) process.kill(-server.pid);
  rmSync(state, { recursive: true, force: true });
});

const b64 = (n) => randomBytes(n).toString("base64");
const id = () => randomBytes(32).toString("hex");

async function call(method, path, body, token) {
  const response = await fetch(base + path, {
    method,
    headers: { "Content-Type": "application/json", ...(token && { Authorization: `Bearer ${token}` }) },
    body: body && JSON.stringify(body),
  });
  return { status: response.status, body: await response.json() };
}

function person() {
  return {
    username: `u${randomBytes(6).toString("hex")}`, salt: b64(16), iterations: 600_000, authKey: b64(32),
    wrappedKey: b64(60), recoveryAuthKey: b64(32), recoveryWrappedKey: b64(60),
  };
}

async function join_() {
  const user = person();
  const { status, body } = await call("POST", "/v1/account", user);
  assert.equal(status, 201);
  return { ...user, token: body.token };
}

test("reports its status", async () => {
  const { body } = await call("GET", "/v1/status");
  assert.deepEqual(body, { service: "pontil-sync", version: 1, registration: "open" });
});

test("registers once per username and signs in with the right key only", async () => {
  const user = await join_();
  assert.equal((await call("POST", "/v1/account", { ...person(), username: user.username })).body.error, "username_taken");
  const good = await call("POST", "/v1/session", { username: user.username, authKey: user.authKey });
  assert.equal(good.body.wrappedKey, user.wrappedKey);
  const bad = await call("POST", "/v1/session", { username: user.username, authKey: b64(32) });
  assert.deepEqual([bad.status, bad.body.error], [401, "wrong_credentials"]);
});

test("does not reveal whether a username exists", async () => {
  const first = await call("POST", "/v1/challenge", { username: "nobody-here" });
  const second = await call("POST", "/v1/challenge", { username: "nobody-here" });
  assert.equal(first.status, 200);
  assert.deepEqual(first.body, second.body);
  assert.equal(Buffer.from(first.body.salt, "base64").length, 16);
});

test("refuses weak key derivation", async () => {
  assert.equal((await call("POST", "/v1/account", { ...person(), iterations: 1000 })).status, 400);
});

test("limits password guesses", async () => {
  const user = await join_();
  const replies = [];
  for (let i = 0; i < 12; i++) replies.push(await call("POST", "/v1/session", { username: user.username, authKey: b64(32) }));
  assert.equal(replies.at(-1).body.error, "too_many_attempts");
});

test("changing the password signs out other Macs", async () => {
  const user = await join_();
  const change = { salt: b64(16), iterations: 600_000, authKey: b64(32), wrappedKey: b64(60) };
  const { body } = await call("PUT", "/v1/password", change, user.token);
  assert.equal((await call("POST", "/v1/sync", { cursor: 0, push: [] }, user.token)).status, 401);
  assert.equal((await call("POST", "/v1/sync", { cursor: 0, push: [] }, body.token)).status, 200);
});

test("recovery opens the account and returns the recovery copy of the key", async () => {
  const user = await join_();
  const { body } = await call("POST", "/v1/recovery", { username: user.username, authKey: user.recoveryAuthKey });
  assert.equal(body.wrappedKey, user.recoveryWrappedKey);
});

test("delivers changes in order and rejects stale ones", async () => {
  const user = await join_();
  const a = id(), b = id();
  const first = await call("POST", "/v1/sync", { cursor: 0, push: [{ id: a, base: 0, data: "A".repeat(44) }, { id: b, base: 0, data: "B".repeat(44) }] }, user.token);
  assert.deepEqual(first.body.applied.map((x) => x.seq).sort(), [1, 2]);
  assert.deepEqual([first.body.changes, first.body.cursor, first.body.more], [[], 2, false]);

  const other = await call("POST", "/v1/sync", { cursor: 0, push: [] }, user.token);
  assert.deepEqual(other.body.changes.map((x) => x.id), [a, b]);

  const edit = await call("POST", "/v1/sync", { cursor: 2, push: [{ id: a, base: 1, data: "C".repeat(44) }] }, user.token);
  assert.deepEqual(edit.body.applied, [{ id: a, seq: 3 }]);
  const stale = await call("POST", "/v1/sync", { cursor: 2, push: [{ id: a, base: 1, data: "D".repeat(44) }] }, user.token);
  assert.deepEqual(stale.body.applied, []);
  assert.deepEqual(stale.body.changes, [{ id: a, seq: 3, data: "C".repeat(44) }]);
});

test("pages through a large account without gaps", async () => {
  const user = await join_();
  for (let batch = 0; batch < 3; batch++) {
    const push = Array.from({ length: 400 }, () => ({ id: id(), base: 0, data: "x".repeat(60) }));
    assert.equal((await call("POST", "/v1/sync", { cursor: 0, push }, user.token)).body.applied.length, 400);
  }
  const seen = new Set();
  let cursor = 0, more = true, rounds = 0;
  while (more) {
    const { body } = await call("POST", "/v1/sync", { cursor, push: [] }, user.token);
    body.changes.forEach((x) => seen.add(x.id));
    ({ cursor, more } = body);
    assert.ok(++rounds < 10);
  }
  assert.equal(seen.size, 1200);
});

test("accounts cannot see each other", async () => {
  const [one, two] = [await join_(), await join_()];
  await call("POST", "/v1/sync", { cursor: 0, push: [{ id: id(), base: 0, data: "s".repeat(44) }] }, one.token);
  assert.deepEqual((await call("POST", "/v1/sync", { cursor: 0, push: [] }, two.token)).body.changes, []);
});

test("deleting an account needs the password and removes everything", async () => {
  const user = await join_();
  assert.equal((await call("DELETE", "/v1/account", { authKey: b64(32) }, user.token)).status, 401);
  assert.equal((await call("DELETE", "/v1/account", { authKey: user.authKey }, user.token)).status, 200);
  assert.equal((await call("POST", "/v1/session", { username: user.username, authKey: user.authKey })).status, 401);
});

test("rejects malformed input", async () => {
  const user = await join_();
  for (const push of [null, [{ id: "short", base: 0, data: "x".repeat(44) }], [{ id: id(), base: -1, data: "x".repeat(44) }]]) {
    assert.equal((await call("POST", "/v1/sync", { cursor: 0, push }, user.token)).status, 400);
  }
  assert.equal((await call("GET", "/v1/nothing")).status, 404);
});
