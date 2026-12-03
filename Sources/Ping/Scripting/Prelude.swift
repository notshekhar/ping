/// JavaScript loaded before user scripts. Implements Bruno's script API (`bru`, `req`, `res`, `test`, `expect`,
/// `console`) on top of a plain JSON state object, so the native side only passes JSON in and reads JSON out.
enum ScriptPrelude {
    static let source = #"""
var __state = JSON.parse(globalThis.__input);
(function () {
  "use strict";
  const S = __state;
  S.logs = []; S.tests = []; S.errors = [];
  S.envChanges = {}; S.runtimeChanges = {}; S.persist = {};
  const env = S.env || (S.env = {});
  const runtime = S.runtime || (S.runtime = {});
  const collectionVars = S.collectionVars || {};
  const folderVars = S.folderVars || {};
  const requestVars = S.requestVars || {};
  const processEnv = S.processEnv || {};

  // ---------- helpers ----------
  const show = (x) => {
    if (typeof x === "string") return x;
    if (x instanceof Error) return x.stack || String(x);
    try { const s = JSON.stringify(x, null, 2); return s === undefined ? String(x) : s; } catch (e) { return String(x); }
  };
  const log = (level) => (...a) => S.logs.push({ level, text: a.map(show).join(" ") });
  globalThis.console = { log: log("log"), info: log("info"), debug: log("debug"), warn: log("warn"), error: log("error") };

  const asText = (v) => (v === undefined || v === null) ? v : (typeof v === "string" ? v : JSON.stringify(v));

  function lookup(name) {
    if (name.startsWith("process.env.")) return processEnv[name.slice(12)];
    if (name in runtime) return runtime[name];
    if (name in requestVars) return requestVars[name];
    if (name in folderVars) return folderVars[name];
    if (name in env) return env[name];
    return collectionVars[name];
  }

  function interpolate(str) {
    if (typeof str !== "string") return str;
    return str.replace(/\{\{\s*([^{}]+?)\s*\}\}/g, (m, k) => {
      const v = lookup(k);
      return v === undefined ? m : (typeof v === "string" ? v : JSON.stringify(v));
    });
  }

  function get(obj, path) {
    if (!path) return obj;
    const parts = String(path).replace(/\[(\w+)\]/g, ".$1").replace(/^\./, "").split(".");
    let cur = obj;
    for (const p of parts) { if (cur === undefined || cur === null) return undefined; cur = cur[p]; }
    return cur;
  }

  const tryJSON = (s) => { if (typeof s !== "string") return s; try { return JSON.parse(s); } catch (e) { return s; } };

  // ---------- bru ----------
  globalThis.bru = {
    getEnvName: () => S.envName || null,
    getEnvVar: (k) => env[k],
    setEnvVar: (k, v, opts) => {
      const s = asText(v); env[k] = s; S.envChanges[k] = (s === undefined ? null : s);
      if (opts && opts.persist) S.persist[k] = true;
    },
    hasEnvVar: (k) => Object.prototype.hasOwnProperty.call(env, k),
    deleteEnvVar: (k) => { delete env[k]; S.envChanges[k] = null; },
    getVar: (k) => runtime[k],
    setVar: (k, v) => { runtime[k] = v; S.runtimeChanges[k] = (v === undefined ? null : v); },
    hasVar: (k) => Object.prototype.hasOwnProperty.call(runtime, k),
    deleteVar: (k) => { delete runtime[k]; S.runtimeChanges[k] = null; },
    deleteAllVars: () => { for (const k of Object.keys(runtime)) { delete runtime[k]; S.runtimeChanges[k] = null; } },
    getCollectionVar: (k) => collectionVars[k],
    getFolderVar: (k) => folderVars[k],
    getRequestVar: (k) => requestVars[k],
    getProcessEnv: (k) => processEnv[k],
    getCollectionName: () => S.collectionName,
    interpolate,
    cwd: () => S.cwd,
    sleep: (ms) => Promise.resolve(),
    setNextRequest: (name) => { S.nextRequest = name; },
    runner: {
      setNextRequest: (name) => { S.nextRequest = name; },
      skipRequest: () => { S.skip = true; },
      stopExecution: () => { S.stop = true; },
    },
  };

  // ---------- req ----------
  const R = S.req || (S.req = { url: "", method: "GET", headers: {}, body: null });
  const findHeader = (n) => Object.keys(R.headers).find((k) => k.toLowerCase() === String(n).toLowerCase());
  const touch = (what) => { (R.changed || (R.changed = {}))[what] = true; };
  globalThis.req = {
    getUrl: () => R.url, setUrl: (u) => { R.url = String(u); touch("url"); },
    getMethod: () => R.method, setMethod: (m) => { R.method = String(m).toUpperCase(); touch("method"); },
    getName: () => R.name,
    getAuthMode: () => R.authMode,
    getHeader: (n) => { const k = findHeader(n); return k === undefined ? undefined : R.headers[k]; },
    getHeaders: () => Object.assign({}, R.headers),
    setHeader: (n, v) => { const k = findHeader(n); if (k !== undefined && k !== n) delete R.headers[k]; R.headers[n] = String(v); touch("headers"); },
    setHeaders: (h) => { R.headers = {}; for (const k of Object.keys(h || {})) R.headers[k] = String(h[k]); touch("headers"); },
    deleteHeader: (n) => { const k = findHeader(n); if (k !== undefined) { delete R.headers[k]; touch("headers"); } },
    getBody: (opts) => (opts && opts.raw) ? R.body : tryJSON(R.body),
    setBody: (b) => { R.body = asText(b); touch("body"); },
    getTimeout: () => R.timeout, setTimeout: (t) => { R.timeout = t; touch("timeout"); },
    get url() { return R.url; }, set url(u) { this.setUrl(u); },
    get method() { return R.method; }, set method(m) { this.setMethod(m); },
    get headers() { return R.headers; },
    get body() { return tryJSON(R.body); }, set body(b) { this.setBody(b); },
  };

  // ---------- res ----------
  if (S.res) {
    const RS = S.res;
    let body = tryJSON(RS.body);
    const res = function (path) { return get(body, path); };
    Object.defineProperty(res, "body", { get: () => body, set: (b) => { body = b; } });
    res.status = RS.status;
    res.statusText = RS.statusText;
    res.headers = RS.headers || {};
    res.responseTime = RS.responseTime;
    res.url = RS.url;
    res.getStatus = () => RS.status;
    res.getStatusText = () => RS.statusText;
    res.getHeader = (n) => { const k = Object.keys(res.headers).find((x) => x.toLowerCase() === String(n).toLowerCase()); return k === undefined ? undefined : res.headers[k]; };
    res.getHeaders = () => res.headers;
    res.getBody = () => body;
    res.setBody = (b) => { body = b; };
    res.getResponseTime = () => RS.responseTime;
    res.getUrl = () => RS.url;
    res.getSize = () => ({ body: RS.size || 0, header: 0, total: RS.size || 0 });
    globalThis.res = res;
  }

  // ---------- expect (chai-compatible subset) ----------
  function deepEqual(a, b) {
    if (a === b) return true;
    if (typeof a !== typeof b || a === null || b === null || typeof a !== "object") return a !== a && b !== b;
    if (Array.isArray(a) !== Array.isArray(b)) return false;
    const ka = Object.keys(a), kb = Object.keys(b);
    if (ka.length !== kb.length) return false;
    return ka.every((k) => deepEqual(a[k], b[k]));
  }
  const typeOf = (v) => v === null ? "null" : Array.isArray(v) ? "array" : typeof v;
  const fmt = (v) => { try { return typeof v === "string" ? JSON.stringify(v) : (JSON.stringify(v) ?? String(v)); } catch (e) { return String(v); } };

  class Assertion {
    constructor(value, message) { this._v = value; this._neg = false; this._deep = false; this._msg = message; }
    _assert(ok, positive, negative) {
      if (this._neg ? ok : !ok) throw new Error((this._msg ? this._msg + ": " : "") + (this._neg ? negative : positive));
      return this;
    }
    get to() { return this; } get be() { return this; } get been() { return this; } get is() { return this; }
    get that() { return this; } get which() { return this; } get and() { return this; } get has() { return this; }
    get have() { return this; } get with() { return this; } get at() { return this; } get of() { return this; }
    get same() { return this; } get does() { return this; } get still() { return this; }
    get not() { this._neg = !this._neg; return this; }
    get deep() { this._deep = true; return this; }
    get ok() { return this._assert(!!this._v, `expected ${fmt(this._v)} to be truthy`, `expected ${fmt(this._v)} to be falsy`); }
    get true() { return this._assert(this._v === true, `expected ${fmt(this._v)} to be true`, `expected ${fmt(this._v)} not to be true`); }
    get false() { return this._assert(this._v === false, `expected ${fmt(this._v)} to be false`, `expected ${fmt(this._v)} not to be false`); }
    get null() { return this._assert(this._v === null, `expected ${fmt(this._v)} to be null`, `expected value not to be null`); }
    get undefined() { return this._assert(this._v === undefined, `expected ${fmt(this._v)} to be undefined`, `expected value not to be undefined`); }
    get exist() { return this._assert(this._v !== null && this._v !== undefined, `expected value to exist`, `expected ${fmt(this._v)} not to exist`); }
    get empty() {
      const v = this._v;
      const e = v == null || (typeof v === "string" || Array.isArray(v) ? v.length === 0 : typeof v === "object" ? Object.keys(v).length === 0 : false);
      return this._assert(e, `expected ${fmt(v)} to be empty`, `expected ${fmt(v)} not to be empty`);
    }
    equal(x) {
      const ok = this._deep ? deepEqual(this._v, x) : this._v === x;
      return this._assert(ok, `expected ${fmt(this._v)} to equal ${fmt(x)}`, `expected ${fmt(this._v)} not to equal ${fmt(x)}`);
    }
    equals(x) { return this.equal(x); } eq(x) { return this.equal(x); }
    eql(x) { return this._assert(deepEqual(this._v, x), `expected ${fmt(this._v)} to deeply equal ${fmt(x)}`, `expected ${fmt(this._v)} not to deeply equal ${fmt(x)}`); }
    above(n) { return this._assert(this._v > n, `expected ${fmt(this._v)} to be above ${n}`, `expected ${fmt(this._v)} to be at most ${n}`); }
    gt(n) { return this.above(n); } greaterThan(n) { return this.above(n); }
    least(n) { return this._assert(this._v >= n, `expected ${fmt(this._v)} to be at least ${n}`, `expected ${fmt(this._v)} to be below ${n}`); }
    gte(n) { return this.least(n); }
    below(n) { return this._assert(this._v < n, `expected ${fmt(this._v)} to be below ${n}`, `expected ${fmt(this._v)} to be at least ${n}`); }
    lt(n) { return this.below(n); } lessThan(n) { return this.below(n); }
    most(n) { return this._assert(this._v <= n, `expected ${fmt(this._v)} to be at most ${n}`, `expected ${fmt(this._v)} to be above ${n}`); }
    lte(n) { return this.most(n); }
    within(a, b) { return this._assert(this._v >= a && this._v <= b, `expected ${fmt(this._v)} to be within ${a}..${b}`, `expected ${fmt(this._v)} not to be within ${a}..${b}`); }
    a(t) { const ty = typeOf(this._v); return this._assert(ty === String(t).toLowerCase(), `expected ${fmt(this._v)} to be a ${t}`, `expected ${fmt(this._v)} not to be a ${t}`); }
    an(t) { return this.a(t); }
    instanceOf(c) { return this._assert(this._v instanceof c, `expected value to be an instance of ${c && c.name}`, `expected value not to be an instance of ${c && c.name}`); }
    include(x) {
      const v = this._v;
      let ok;
      if (typeof v === "string") ok = v.includes(x);
      else if (Array.isArray(v)) ok = v.some((e) => this._deep ? deepEqual(e, x) : e === x);
      else if (v && typeof v === "object") ok = typeof x === "object" ? Object.keys(x).every((k) => deepEqual(v[k], x[k])) : Object.prototype.hasOwnProperty.call(v, x);
      else ok = false;
      return this._assert(ok, `expected ${fmt(v)} to include ${fmt(x)}`, `expected ${fmt(v)} not to include ${fmt(x)}`);
    }
    includes(x) { return this.include(x); } contain(x) { return this.include(x); } contains(x) { return this.include(x); }
    property(name, val) {
      const has = this._v != null && (typeof this._v === "object" || typeof this._v === "function") && name in Object(this._v);
      if (arguments.length < 2) { this._assert(has, `expected ${fmt(this._v)} to have property ${fmt(name)}`, `expected value not to have property ${fmt(name)}`); }
      else { this._assert(has && (this._deep ? deepEqual(this._v[name], val) : this._v[name] === val), `expected property ${fmt(name)} to equal ${fmt(val)} (got ${fmt(has ? this._v[name] : undefined)})`, `expected property ${fmt(name)} not to equal ${fmt(val)}`); }
      if (has && !this._neg) this._v = this._v[name];
      return this;
    }
    nested(path) { return this; }
    lengthOf(n) { const l = this._v == null ? undefined : this._v.length; return this._assert(l === n, `expected length ${l} to be ${n}`, `expected length not to be ${n}`); }
    length(n) { return this.lengthOf(n); }
    match(re) { return this._assert(re.test(String(this._v)), `expected ${fmt(this._v)} to match ${re}`, `expected ${fmt(this._v)} not to match ${re}`); }
    oneOf(list) { return this._assert(list.includes(this._v), `expected ${fmt(this._v)} to be one of ${fmt(list)}`, `expected ${fmt(this._v)} not to be one of ${fmt(list)}`); }
    keys(...ks) {
      const want = ks.length === 1 && Array.isArray(ks[0]) ? ks[0] : ks;
      const have = Object.keys(this._v || {});
      return this._assert(want.every((k) => have.includes(k)), `expected ${fmt(this._v)} to have keys ${fmt(want)}`, `expected value not to have keys ${fmt(want)}`);
    }
    key(k) { return this.keys(k); }
    satisfy(fn) { return this._assert(!!fn(this._v), `expected ${fmt(this._v)} to satisfy the predicate`, `expected ${fmt(this._v)} not to satisfy the predicate`); }
    throw(re) {
      let threw = false, err;
      try { this._v(); } catch (e) { threw = true; err = e; }
      const ok = threw && (!re || (re instanceof RegExp ? re.test(String(err && err.message)) : String(err && err.message).includes(re)));
      return this._assert(ok, `expected function to throw`, `expected function not to throw`);
    }
  }
  // Jest-style matchers (Ping's preferred style); chai chains above keep working.
  Object.assign(Assertion.prototype, {
    toBe(x) { return this.equal(x); },
    toEqual(x) { return this.eql(x); },
    toStrictEqual(x) { return this.eql(x); },
    toBeTruthy() { return this.ok; },
    toBeFalsy() { this._neg = !this._neg; return this.ok; },
    toBeDefined() { this._neg = !this._neg; return this.undefined; },
    toBeUndefined() { return this.undefined; },
    toBeNull() { return this.null; },
    toContain(x) { return this.include(x); },
    toHaveLength(n) { return this.lengthOf(n); },
    toHaveProperty(k, v) { return arguments.length > 1 ? this.property(k, v) : this.property(k); },
    toBeGreaterThan(n) { return this.above(n); },
    toBeGreaterThanOrEqual(n) { return this.least(n); },
    toBeLessThan(n) { return this.below(n); },
    toBeLessThanOrEqual(n) { return this.most(n); },
    toMatch(re) { return this.match(re instanceof RegExp ? re : new RegExp(re)); },
    toBeOneOf(list) { return this.oneOf(list); },
    toBeInstanceOf(c) { return this.instanceOf(c); },
    toThrow(re) { return this.throw(re); },
  });
  globalThis.expect = (v, msg) => new Assertion(v, msg);
  globalThis.assert = (cond, msg) => { if (!cond) throw new Error(msg || "assertion failed"); };
  globalThis.chai = { expect: globalThis.expect };

  // ---------- test ----------
  const record = (name, passed, error) => S.tests.push({ name: String(name), passed, error: error ? String(error && error.message || error) : null, kind: "test" });
  globalThis.test = (name, fn) => {
    try {
      const r = fn();
      if (r && typeof r.then === "function") {
        return r.then(() => record(name, true), (e) => record(name, false, e));
      }
      record(name, true);
    } catch (e) { record(name, false, e); }
  };

  // ---------- Ping API (preferred) ----------
  const headerBag = (getAll, get, set, del) => ({
    get: (n) => get(n), set: (n, v) => set(n, v), delete: (n) => del(n),
    has: (n) => get(n) !== undefined, all: () => getAll(),
  });
  globalThis.ping = {
    env: {
      get: (k) => bru.getEnvVar(k),
      set: (k, v, opts) => bru.setEnvVar(k, v, opts),
      has: (k) => bru.hasEnvVar(k),
      delete: (k) => bru.deleteEnvVar(k),
      get name() { return bru.getEnvName(); },
    },
    vars: {
      get: (k) => bru.getVar(k),
      set: (k, v) => bru.setVar(k, v),
      has: (k) => bru.hasVar(k),
      delete: (k) => bru.deleteVar(k),
      clear: () => bru.deleteAllVars(),
    },
    collection: { get name() { return S.collectionName; }, vars: { get: (k) => collectionVars[k] } },
    folder: { vars: { get: (k) => folderVars[k] } },
    processEnv: (k) => processEnv[k],
    interpolate,
    next: (name) => { S.nextRequest = name; },
    skip: () => { S.skip = true; },
    stop: () => { S.stop = true; },
    sleep: (ms) => Promise.resolve(),
  };
  globalThis.request = {
    get url() { return R.url; }, set url(u) { req.setUrl(u); },
    get method() { return R.method; }, set method(m) { req.setMethod(m); },
    get name() { return R.name; },
    get body() { return R.body; }, set body(b) { req.setBody(b); },
    get json() { return tryJSON(R.body); }, set json(v) { req.setBody(v); },
    headers: headerBag(() => req.getHeaders(), (n) => req.getHeader(n), (n, v) => req.setHeader(n, v), (n) => req.deleteHeader(n)),
    set timeout(t) { req.setTimeout(t); }, get timeout() { return R.timeout; },
  };
  if (globalThis.res) {
    const r = globalThis.res;
    const response = function (path) { return r(path); };
    Object.defineProperties(response, {
      status: { get: () => r.status }, statusText: { get: () => r.statusText },
      json: { get: () => r.body }, body: { get: () => r.body },
      text: { get: () => (typeof r.body === "string" ? r.body : JSON.stringify(r.body)) },
      time: { get: () => r.responseTime }, url: { get: () => r.url },
      size: { get: () => (S.res && S.res.size) || 0 },
    });
    response.get = (path) => r(path);
    response.headers = headerBag(() => r.getHeaders(), (n) => r.getHeader(n), () => {}, () => {});
    globalThis.response = response;
  }

  globalThis.require = (m) => { throw new Error(`require("${m}") isn't available in Ping scripts yet`); };
  globalThis.setTimeout = (fn, ms) => { Promise.resolve().then(fn); return 0; };
  globalThis.clearTimeout = () => {};

  // ---------- declarative assertions (Bruno `assertions:` blocks) ----------
  function parseValue(raw) {
    if (raw === undefined || raw === null) return raw;
    const s = interpolate(String(raw)).trim();
    if (/^-?\d+(\.\d+)?$/.test(s)) return Number(s);
    if (s === "true") return true;
    if (s === "false") return false;
    if (s === "null") return null;
    if (s === "undefined") return undefined;
    if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) return s.slice(1, -1);
    if ((s.startsWith("[") || s.startsWith("{"))) { try { return JSON.parse(s); } catch (e) {} }
    return s;
  }
  globalThis.__runAssertions = (list) => {
    for (const a of list || []) {
      const label = `${a.expression} ${a.operator}${a.value !== undefined && a.value !== null ? " " + a.value : ""}`;
      try {
        const actual = (new Function("res", "req", "bru", "response", "request", "ping", "return (" + a.expression + ");"))(
          globalThis.res, globalThis.req, globalThis.bru, globalThis.response, globalThis.request, globalThis.ping);
        const want = parseValue(a.value);
        const e = expect(actual);
        switch (a.operator) {
          case "eq": typeof want === "object" && want !== null ? e.to.eql(want) : e.to.equal(want); break;
          case "neq": typeof want === "object" && want !== null ? e.not.to.eql(want) : e.not.to.equal(want); break;
          case "gt": e.to.be.above(want); break;
          case "gte": e.to.be.at.least(want); break;
          case "lt": e.to.be.below(want); break;
          case "lte": e.to.be.at.most(want); break;
          case "in": expect(want).to.include(actual); break;
          case "notIn": expect(want).not.to.include(actual); break;
          case "contains": e.to.include(want); break;
          case "notContains": e.not.to.include(want); break;
          case "length": e.to.have.lengthOf(want); break;
          case "matches": e.to.match(new RegExp(want)); break;
          case "notMatches": e.not.to.match(new RegExp(want)); break;
          case "startsWith": expect(String(actual).startsWith(want)).to.be.true; break;
          case "endsWith": expect(String(actual).endsWith(want)).to.be.true; break;
          case "between": { const [lo, hi] = Array.isArray(want) ? want : String(want).split(",").map(Number); e.to.be.within(lo, hi); break; }
          case "isEmpty": e.to.be.empty; break;
          case "isNotEmpty": e.not.to.be.empty; break;
          case "isNull": e.to.be.null; break;
          case "isUndefined": e.to.be.undefined; break;
          case "isDefined": e.not.to.be.undefined; break;
          case "isTruthy": e.to.be.ok; break;
          case "isFalsy": e.not.to.be.ok; break;
          case "isJson": expect(actual !== null && typeof actual === "object").to.be.true; break;
          case "isNumber": e.to.be.a("number"); break;
          case "isString": e.to.be.a("string"); break;
          case "isBoolean": e.to.be.a("boolean"); break;
          case "isArray": e.to.be.an("array"); break;
          default: throw new Error(`unknown operator "${a.operator}"`);
        }
        S.tests.push({ name: label, passed: true, error: null, kind: "assert" });
      } catch (err) {
        S.tests.push({ name: label, passed: false, error: String(err && err.message || err), kind: "assert" });
      }
    }
  };

  globalThis.__finish = () => {
    if (globalThis.res) { try { S.resBody = JSON.stringify(globalThis.res.body); } catch (e) {} }
    globalThis.__output = JSON.stringify(S);
  };
})();
"""#
}
