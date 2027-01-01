// Lets pages use the passkeys in Pontil's vault through the standard Web Authentication functions. It runs inside the page,
// so it holds no secrets: it only passes questions on. Pontil itself checks which site is asking, and asks the person.
(() => {
  "use strict";
  if (!window.isSecureContext || window.__pontilPasskeys) return;
  Object.defineProperty(window, "__pontilPasskeys", { value: true });
  const { JSON: json, Promise: Later, DOMException: Problem, CustomEvent: Message, Uint8Array: Bytes, ArrayBuffer: Buffer, Object: Plain } = window;
  const toText = window.btoa.bind(window), toBytes = window.atob.bind(window);
  const listen = document.addEventListener.bind(document), send = document.dispatchEvent.bind(document);
  const container = navigator.credentials ?? {};
  const original = { create: container.create?.bind(container), get: container.get?.bind(container) };

  const encode = (data) => {
    if (typeof data === "string") return data;
    const bytes = Buffer.isView(data) ? new Bytes(data.buffer, data.byteOffset, data.byteLength) : new Bytes(data);
    let text = "";
    for (let index = 0; index < bytes.length; index += 1) text += String.fromCharCode(bytes[index]);
    return toText(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  };
  const decode = (text) => Bytes.from(toBytes(text.replace(/-/g, "+").replace(/_/g, "/")), (character) => character.charCodeAt(0)).buffer;

  const open = new Map();
  listen("pontil-passkey-answer", (event) => {
    let answer;
    try { answer = json.parse(String(event.detail)); } catch { return; }
    const finish = open.get(answer.for);
    open.delete(answer.for);
    finish?.(answer);
  }, true);

  const ask = (action, options, signal) => new Later((resolve, reject) => {
    if (signal?.aborted) { reject(signal.reason ?? new Problem("The request was cancelled.", "AbortError")); return; }
    const id = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
    const stop = () => {
      if (!open.delete(id)) return;
      send(new Message("pontil-passkey-ask", { detail: json.stringify({ id, action: "cancel" }) }));
      reject(signal.reason ?? new Problem("The request was cancelled.", "AbortError"));
    };
    open.set(id, (answer) => {
      signal?.removeEventListener("abort", stop);
      if (answer.error) reject(new Problem(answer.message ?? "The request was not allowed, or it took too long.", answer.error)); else resolve(answer);
    });
    signal?.addEventListener("abort", stop, { once: true });
    send(new Message("pontil-passkey-ask", { detail: json.stringify({ id, action, options }) }));
  });

  // Sites check what kind of object they get, so the answers look exactly like WebKit's own.
  if (!window.PublicKeyCredential) window.PublicKeyCredential = class PublicKeyCredential {};
  if (!window.AuthenticatorAttestationResponse) window.AuthenticatorAttestationResponse = class AuthenticatorAttestationResponse {};
  if (!window.AuthenticatorAssertionResponse) window.AuthenticatorAssertionResponse = class AuthenticatorAssertionResponse {};
  const shape = (kind, values) => {
    const result = Plain.create(kind.prototype);
    for (const [name, value] of Plain.entries(values)) Plain.defineProperty(result, name, { value, enumerable: typeof value !== "function", configurable: true });
    return result;
  };
  const credential = (answer, response, extensions, details) => shape(window.PublicKeyCredential, {
    id: answer.id, rawId: decode(answer.id), type: "public-key", authenticatorAttachment: "platform", response,
    getClientExtensionResults: () => ({ ...extensions }),
    toJSON: () => ({ id: answer.id, rawId: answer.id, type: "public-key", authenticatorAttachment: "platform", clientExtensionResults: { ...extensions }, response: details }),
  });

  async function create(options) {
    const key = options?.publicKey;
    if (!key) { if (original.create) return original.create(options); throw new TypeError("No kind of credential was asked for."); }
    if (!key.rp || !key.user || !key.challenge) throw new TypeError("rp, user and challenge are required.");
    const answer = await ask(options.mediation === "conditional" ? "upgrade" : "create", {
      challenge: encode(key.challenge), site: key.rp.id, siteName: String(key.rp.name ?? ""), userHandle: encode(key.user.id), username: String(key.user.name ?? ""), displayName: String(key.user.displayName ?? ""),
      algorithms: key.pubKeyCredParams?.length ? key.pubKeyCredParams.map((item) => Number(item.alg)) : undefined, excluded: key.excludeCredentials?.map((item) => encode(item.id)),
    }, options.signal);
    const extensions = key.extensions?.credProps ? { credProps: { rk: true } } : {};
    const response = shape(window.AuthenticatorAttestationResponse, {
      clientDataJSON: decode(answer.clientDataJSON), attestationObject: decode(answer.attestationObject), getAuthenticatorData: () => decode(answer.authenticatorData), getPublicKey: () => decode(answer.publicKey),
      getPublicKeyAlgorithm: () => -7, getTransports: () => ["hybrid", "internal"],
    });
    return credential(answer, response, extensions, {
      clientDataJSON: answer.clientDataJSON, attestationObject: answer.attestationObject, authenticatorData: answer.authenticatorData, publicKey: answer.publicKey, publicKeyAlgorithm: -7, transports: ["hybrid", "internal"],
    });
  }

  async function get(options) {
    const key = options?.publicKey;
    if (!key) { if (original.get) return original.get(options); return null; }
    if (!key.challenge) throw new TypeError("challenge is required.");
    const answer = await ask(options.mediation === "conditional" ? "offer" : "get", { challenge: encode(key.challenge), site: key.rpId, allowed: key.allowCredentials?.map((item) => encode(item.id)) }, options.signal);
    const response = shape(window.AuthenticatorAssertionResponse, {
      clientDataJSON: decode(answer.clientDataJSON), authenticatorData: decode(answer.authenticatorData), signature: decode(answer.signature), userHandle: decode(answer.userHandle),
    });
    return credential(answer, response, {}, { clientDataJSON: answer.clientDataJSON, authenticatorData: answer.authenticatorData, signature: answer.signature, userHandle: answer.userHandle });
  }

  const put = (object, name, value) => { try { Plain.defineProperty(object, name, { value, writable: true, configurable: true, enumerable: true }); } catch {} };
  if (!navigator.credentials) put(navigator, "credentials", container);
  const home = window.CredentialsContainer?.prototype ?? container;
  put(home, "create", function (options) { return create(options); });
  put(home, "get", function (options) { return get(options); });

  put(window.PublicKeyCredential, "isUserVerifyingPlatformAuthenticatorAvailable", async () => true);
  put(window.PublicKeyCredential, "isConditionalMediationAvailable", async () => true);
  put(window.PublicKeyCredential, "getClientCapabilities", async () => ({
    conditionalCreate: false, conditionalGet: true, hybridTransport: false, passkeyPlatformAuthenticator: true, relatedOrigins: false, signalAllAcceptedCredentials: false, signalCurrentUserDetails: false,
    signalUnknownCredential: false, userVerifyingPlatformAuthenticator: true,
  }));
  const fromJSON = (list) => list?.map((item) => ({ ...item, id: decode(item.id) }));
  put(window.PublicKeyCredential, "parseCreationOptionsFromJSON", (options) => ({
    ...options, challenge: decode(options.challenge), user: { ...options.user, id: decode(options.user.id) }, excludeCredentials: fromJSON(options.excludeCredentials) ?? [],
  }));
  put(window.PublicKeyCredential, "parseRequestOptionsFromJSON", (options) => ({ ...options, challenge: decode(options.challenge), allowCredentials: fromJSON(options.allowCredentials) ?? [] }));
})();
