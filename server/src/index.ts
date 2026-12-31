/**
 * Pontil Sync. Stores accounts and encrypted records for the Pontil browser.
 *
 * The server never receives a password, an encryption key or readable data. It checks a key derived from the
 * password, hands back the person's own encrypted key, and orders encrypted records so Macs can agree.
 */
interface Env {
  DB: D1Database;
  INVITE_CODE?: string;
}

type Json = Record<string, unknown>;

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const SESSION_LIFETIME = 180 * DAY;
const MINIMUM_ITERATIONS = 600_000;
const MAXIMUM_BODY = 1_500_000;
const MAXIMUM_PUSH = 500;
const MAXIMUM_RECORD = 64_000;
const MAXIMUM_RECORDS = 100_000;
const PAGE = 500;
const PAGE_BYTES = 4_000_000;

class Failure extends Error {
  readonly status: number;
  readonly code: string;
  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

export default {
  async fetch(request, env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      if (error instanceof Failure) return json({ error: error.code }, error.status);
      console.error(error instanceof Error ? error.message : "unknown failure");
      return json({ error: "internal" }, 500);
    }
  },

  async scheduled(_event, env): Promise<void> {
    const now = Date.now();
    await env.DB.batch([
      env.DB.prepare("DELETE FROM sessions WHERE expires < ?").bind(now),
      env.DB.prepare("DELETE FROM attempts WHERE resets < ?").bind(now),
    ]);
  },
} satisfies ExportedHandler<Env>;

async function route(request: Request, env: Env): Promise<Response> {
  const { pathname } = new URL(request.url);
  switch (`${request.method} ${pathname}`) {
    case "GET /":
      return new Response("Pontil Sync is running. Enter this address in Pontil > Settings > Account.\n", {
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    case "GET /v1/status":
      return json({ service: "pontil-sync", version: 1, registration: env.INVITE_CODE ? "invite" : "open" });
    case "POST /v1/account":
      return register(request, env);
    case "POST /v1/challenge":
      return challenge(request, env);
    case "POST /v1/session":
      return signIn(request, env, "password");
    case "POST /v1/recovery":
      return signIn(request, env, "recovery");
    case "DELETE /v1/session":
      return signOut(request, env);
    case "PUT /v1/password":
      return changePassword(request, env);
    case "DELETE /v1/account":
      return deleteAccount(request, env);
    case "POST /v1/sync":
      return sync(request, env);
    default:
      throw new Failure(404, "not_found");
  }
}

// Accounts

async function register(request: Request, env: Env): Promise<Response> {
  const body = await read(request);
  await limit(env, `register:${address(request)}`, 20, HOUR);
  if (env.INVITE_CODE && !(await same(string(body, "invite", 0, 200, ""), env.INVITE_CODE))) {
    throw new Failure(403, "invite_required");
  }
  const username = name(body);
  const credentials = passwordFields(body);
  const recoveryHash = await sha256(key(body, "recoveryAuthKey"));
  const recoveryWrappedKey = string(body, "recoveryWrappedKey", 60, 200);
  const now = Date.now();
  const user = await env.DB.prepare(
    `INSERT INTO users(username, salt, iterations, auth_hash, wrapped_key, recovery_hash, recovery_wrapped_key, created)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(username) DO NOTHING RETURNING id`,
  )
    .bind(
      username,
      credentials.salt,
      credentials.iterations,
      await sha256(credentials.authKey),
      credentials.wrappedKey,
      recoveryHash,
      recoveryWrappedKey,
      now,
    )
    .first<{ id: number }>();
  if (!user) throw new Failure(409, "username_taken");
  const { token, hash } = await newToken();
  await openSession(env, hash, user.id).run();
  return json({ token }, 201);
}

/** Returns the salt for a username. Unknown names get a stable fake one, so the reply does not reveal who exists. */
async function challenge(request: Request, env: Env): Promise<Response> {
  const username = name(await read(request));
  await limit(env, `challenge:${address(request)}`, 120, HOUR);
  const user = await env.DB.prepare("SELECT salt, iterations FROM users WHERE username = ?")
    .bind(username)
    .first<{ salt: string; iterations: number }>();
  // Computed either way, so both answers take the same time.
  const digest = await crypto.subtle.sign("HMAC", await pepper(env), encode(`salt:${username}`));
  return json(user ?? { salt: base64(new Uint8Array(digest).slice(0, 16)), iterations: MINIMUM_ITERATIONS });
}

async function signIn(request: Request, env: Env, method: "password" | "recovery"): Promise<Response> {
  const body = await read(request);
  const username = name(body);
  const authKey = key(body, "authKey");
  // Counted before checking, so parallel guesses cannot slip past the limit.
  await limit(env, `signin-address:${address(request)}`, 60, HOUR);
  await limit(env, `signin-user:${username}`, 10, 15 * MINUTE);
  const user = await env.DB.prepare(
    method === "password"
      ? "SELECT id, auth_hash AS hash, wrapped_key AS wrappedKey FROM users WHERE username = ?"
      : "SELECT id, recovery_hash AS hash, recovery_wrapped_key AS wrappedKey FROM users WHERE username = ?",
  )
    .bind(username)
    .first<{ id: number; hash: string; wrappedKey: string }>();
  const matches = await same(await sha256(authKey), user?.hash ?? "");
  if (!user || !matches) throw new Failure(401, "wrong_credentials");
  const { token, hash } = await newToken();
  await env.DB.batch([
    openSession(env, hash, user.id),
    env.DB.prepare("DELETE FROM attempts WHERE key = ?").bind(`signin-user:${username}`),
  ]);
  return json({ token, wrappedKey: user.wrappedKey });
}

async function signOut(request: Request, env: Env): Promise<Response> {
  await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(await bearerHash(request)).run();
  return json({});
}

/** Replaces the password and ends every session, then opens a fresh one for the Mac that asked. */
async function changePassword(request: Request, env: Env): Promise<Response> {
  const user = await authenticate(request, env);
  const credentials = passwordFields(await read(request));
  const { token, hash } = await newToken();
  await env.DB.batch([
    env.DB.prepare("UPDATE users SET salt = ?, iterations = ?, auth_hash = ?, wrapped_key = ? WHERE id = ?").bind(
      credentials.salt,
      credentials.iterations,
      await sha256(credentials.authKey),
      credentials.wrappedKey,
      user,
    ),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(user),
    openSession(env, hash, user),
  ]);
  return json({ token });
}

async function deleteAccount(request: Request, env: Env): Promise<Response> {
  const user = await authenticate(request, env);
  const authKey = key(await read(request), "authKey");
  await limit(env, `delete:${user}`, 10, 15 * MINUTE);
  const row = await env.DB.prepare("SELECT auth_hash AS hash FROM users WHERE id = ?")
    .bind(user)
    .first<{ hash: string }>();
  if (!row || !(await same(await sha256(authKey), row.hash))) throw new Failure(401, "wrong_credentials");
  await env.DB.batch([
    env.DB.prepare("DELETE FROM records WHERE user_id = ?").bind(user),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(user),
    env.DB.prepare("DELETE FROM users WHERE id = ?").bind(user),
  ]);
  return json({});
}

// Sync

interface PushItem {
  id: string;
  base: number;
  data: string;
}

/**
 * One round trip: applies the caller's changes, then returns everything newer than its cursor.
 *
 * A change is accepted only when `base` matches the stored version. A rejected one is simply missing from
 * `applied`, and the newer version arrives in `changes` for the Mac to merge.
 */
async function sync(request: Request, env: Env): Promise<Response> {
  const user = await authenticate(request, env);
  const body = await read(request);
  const cursor = integer(body, "cursor");
  const push = pushItems(body);

  if (push.some((item) => item.base === 0)) {
    const row = await env.DB.prepare("SELECT records FROM users WHERE id = ?").bind(user).first<{ records: number }>();
    if ((row?.records ?? 0) + push.length > MAXIMUM_RECORDS) throw new Failure(413, "account_full");
  }

  // D1 runs a batch as one transaction, so sequence numbers appear in order to every reader.
  const statements: D1PreparedStatement[] = [];
  if (push.length > 0) {
    statements.push(
      env.DB.prepare(
        `INSERT INTO records(user_id, id, seq, data)
         SELECT ?1, item.value ->> 'id', (SELECT seq FROM users WHERE id = ?1) + item.key + 1, item.value ->> 'data'
         FROM json_each(?2) AS item
         LEFT JOIN records AS old ON old.user_id = ?1 AND old.id = item.value ->> 'id'
         WHERE old.seq IS NULL OR old.seq = item.value ->> 'base'
         ON CONFLICT(user_id, id) DO UPDATE SET seq = excluded.seq, data = excluded.data
         RETURNING id, seq`,
      ).bind(user, JSON.stringify(push)),
      env.DB.prepare("UPDATE users SET seq = seq + ? WHERE id = ?").bind(push.length, user),
    );
  }
  statements.push(
    env.DB.prepare("SELECT seq FROM users WHERE id = ?").bind(user),
    env.DB.prepare("SELECT id, seq, data FROM records WHERE user_id = ? AND seq > ? ORDER BY seq LIMIT ?").bind(
      user,
      cursor,
      PAGE,
    ),
  );
  const results = await env.DB.batch<Json>(statements);

  const applied = (push.length > 0 ? (results[0]?.results ?? []) : []) as unknown as { id: string; seq: number }[];
  const head = Number(results.at(-2)?.results[0]?.seq ?? 0);
  const rows = (results.at(-1)?.results ?? []) as unknown as { id: string; seq: number; data: string }[];

  const own = new Set(applied.map((item) => item.seq));
  const changes: typeof rows = [];
  let bytes = 0;
  let last = cursor;
  let more = rows.length === PAGE;
  for (const row of rows) {
    if (bytes + row.data.length > PAGE_BYTES) {
      more = true;
      break;
    }
    last = row.seq;
    if (own.has(row.seq)) continue;
    bytes += row.data.length;
    changes.push(row);
  }
  return json({ applied, changes, cursor: more ? last : head, more });
}

function pushItems(body: Json): PushItem[] {
  const list = body.push;
  if (!Array.isArray(list) || list.length > MAXIMUM_PUSH) throw new Failure(400, "bad_request");
  const seen = new Set<string>();
  return list.map((item: Json) => {
    const id = string(item, "id", 64, 64);
    if (!/^[0-9a-f]{64}$/.test(id) || seen.has(id)) throw new Failure(400, "bad_request");
    seen.add(id);
    return { id, base: integer(item, "base"), data: string(item, "data", 40, MAXIMUM_RECORD) };
  });
}

// Sessions and limits

function openSession(env: Env, hash: string, user: number): D1PreparedStatement {
  return env.DB.prepare("INSERT INTO sessions(token_hash, user_id, expires) VALUES (?, ?, ?)").bind(
    hash,
    user,
    Date.now() + SESSION_LIFETIME,
  );
}

async function authenticate(request: Request, env: Env): Promise<number> {
  const hash = await bearerHash(request);
  const row = await env.DB.prepare("SELECT user_id, expires FROM sessions WHERE token_hash = ?")
    .bind(hash)
    .first<{ user_id: number; expires: number }>();
  const now = Date.now();
  if (!row || row.expires < now) throw new Failure(401, "signed_out");
  // Renew a session that is still in use, but not on every request.
  if (row.expires - now < SESSION_LIFETIME - 7 * DAY) {
    await env.DB.prepare("UPDATE sessions SET expires = ? WHERE token_hash = ?").bind(now + SESSION_LIFETIME, hash).run();
  }
  return row.user_id;
}

async function bearerHash(request: Request): Promise<string> {
  const header = request.headers.get("Authorization") ?? "";
  if (!header.startsWith("Bearer ") || header.length > 200) throw new Failure(401, "signed_out");
  return sha256(header.slice(7));
}

async function newToken(): Promise<{ token: string; hash: string }> {
  const token = base64(crypto.getRandomValues(new Uint8Array(32)));
  return { token, hash: await sha256(token) };
}

async function limit(env: Env, id: string, maximum: number, window: number): Promise<void> {
  const now = Date.now();
  const row = await env.DB.prepare(
    `INSERT INTO attempts(key, count, resets) VALUES (?1, 1, ?2)
     ON CONFLICT(key) DO UPDATE SET
       count = CASE WHEN attempts.resets < ?3 THEN 1 ELSE attempts.count + 1 END,
       resets = CASE WHEN attempts.resets < ?3 THEN excluded.resets ELSE attempts.resets END
     RETURNING count`,
  )
    .bind(id, now + window, now)
    .first<{ count: number }>();
  if ((row?.count ?? 1) > maximum) throw new Failure(429, "too_many_attempts");
}

async function pepper(env: Env): Promise<CryptoKey> {
  const find = () => env.DB.prepare("SELECT value FROM config WHERE key = 'pepper'").first<{ value: string }>();
  let row = await find();
  if (!row) {
    const fresh = base64(crypto.getRandomValues(new Uint8Array(32)));
    await env.DB.prepare("INSERT INTO config(key, value) VALUES ('pepper', ?) ON CONFLICT(key) DO NOTHING").bind(fresh).run();
    row = (await find()) ?? { value: fresh };
  }
  return crypto.subtle.importKey("raw", encode(row.value), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
}

// Input

async function read(request: Request): Promise<Json> {
  if (Number(request.headers.get("Content-Length") ?? 0) > MAXIMUM_BODY) throw new Failure(413, "too_large");
  const text = await request.text();
  if (text.length > MAXIMUM_BODY) throw new Failure(413, "too_large");
  try {
    const value: unknown = JSON.parse(text);
    if (typeof value === "object" && value !== null && !Array.isArray(value)) return value as Json;
  } catch {
    // Falls through to the same answer as any other malformed body.
  }
  throw new Failure(400, "bad_request");
}

function string(body: Json, field: string, minimum: number, maximum: number, fallback?: string): string {
  const value = body?.[field] ?? fallback;
  if (typeof value !== "string" || value.length < minimum || value.length > maximum) throw new Failure(400, "bad_request");
  return value;
}

function integer(body: Json, field: string): number {
  const value = body?.[field];
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) throw new Failure(400, "bad_request");
  return value;
}

function name(body: Json): string {
  const value = string(body, "username", 3, 32);
  if (!/^[a-z0-9._-]+$/.test(value)) throw new Failure(400, "bad_username");
  return value;
}

/** A 32-byte key in base64. */
function key(body: Json, field: string): string {
  return string(body, field, 44, 44);
}

function passwordFields(body: Json) {
  const iterations = integer(body, "iterations");
  if (iterations < MINIMUM_ITERATIONS || iterations > 10_000_000) throw new Failure(400, "bad_request");
  return {
    salt: string(body, "salt", 24, 64),
    iterations,
    authKey: key(body, "authKey"),
    wrappedKey: string(body, "wrappedKey", 60, 200),
  };
}

function address(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? "local";
}

// Encoding

function encode(text: string): Uint8Array<ArrayBuffer> {
  return new TextEncoder().encode(text) as Uint8Array<ArrayBuffer>;
}

function base64(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes));
}

async function sha256(text: string): Promise<string> {
  return base64(new Uint8Array(await crypto.subtle.digest("SHA-256", encode(text))));
}

/** Compares hashes instead of the values, so timing says nothing about where they differ. */
async function same(a: string, b: string): Promise<boolean> {
  const x = await crypto.subtle.digest("SHA-256", encode(a));
  const y = await crypto.subtle.digest("SHA-256", encode(b));
  return crypto.subtle.timingSafeEqual(x, y);
}

function json(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}
