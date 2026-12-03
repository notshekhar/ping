# Ping 🏓

A fast, native macOS API client (SwiftUI). Requests are plain `.yml` files in a folder you choose, so collections live in git next to your code. Opens Bruno YAML (OpenCollection) collections as-is.

## Install

Needs macOS 14+.

```bash
curl -fsSL https://raw.githubusercontent.com/notshekhar/ping/main/install.sh | bash
```

Installs `/Applications/Ping.app` from the latest release (checksum-verified), or builds it from source when there's no release yet. Re-run it to upgrade.

```bash
curl -fsSL …/install.sh | bash -s -- --version v0.2.0   # pin a version
curl -fsSL …/install.sh | bash -s -- --source           # build from main
curl -fsSL …/install.sh | bash -s -- --uninstall        # remove (keeps ~/.ping)
```

## Build from source

Needs the Xcode Command Line Tools (full Xcode not required).

```bash
./scripts/build-app.sh          # → build/Ping.app
open build/Ping.app
```

## CI / release

Every push and pull request runs `.github/workflows/ci.yml`: build, `Ping --ci` (headless checks for loading, byte-for-byte saves, filter/search, scripting and export), and the app bundle.


Push a `vX.Y.Z` tag; `.github/workflows/release.yml` builds a universal, signed `Ping-macos.zip` (+ `.sha256`) and publishes the GitHub release that `install.sh` downloads.

## What's in it

- **Collections are folders.** Open any folder (⌘O); requests, folder settings and environments are YAML files you can review in PRs. Saving keeps your files' formatting (quotes, `|-` blocks, key order, blank lines).
- **Tabs** like an editor: drag to reorder, ⌘W / ⌘1–9 / ⌃Tab, unsaved dots, and they come back after a restart.
- **⌘P quick open** — VS Code-style fuzzy search over paths, names, URLs and docs.
- **Variables** `{{var}}` (request → folder → environment → collection → `.env`) with live highlighting: green when defined, red when missing; hover to see or add a value. `{{` autocompletes. Path params `/users/:id` are highlighted and get their own table.
- **Bodies**: JSON (auto-close, auto-indent, format/minify, live validation), text, XML, form, multipart with file parts, raw file, GraphQL.
- **Auth**: bearer, basic, inherit (folder → collection).
- **Scripts** (QuickJS, sandboxed: 5 s / 128 MB per run) — before/after request at collection, folder and request level, tests and assertions:
  ```js
  const token = response.json?.data?.token;
  if (token) ping.env.set("userToken", token);

  test("ok", () => expect(response.status).toBe(200));
  ```
  `ping.env` · `ping.vars` · `request` · `response` · Jest-style `expect` (chai works too). Bruno's `bru`/`req`/`res` still run; `Ping --convert-scripts <folder>` rewrites them.
- **Responses**: tree view for JSON / XML / YAML (collapse, filter, copy path or value), pretty / raw, HTML preview, images; tests and console tabs; copy all headers.
- **Server-Sent Events**: `text/event-stream` responses stream live — events with names, ids, timing and a JSON view; filter, follow, stop.
- **WebSocket & Socket.IO**: connect with headers/auth/`{{vars}}`, compose text / JSON / hex messages, emit Socket.IO events, keep saved messages in the file, and watch a live sent/received timeline.
- **UDP**: send datagrams (text / JSON / hex) to `udp://host:port` and see replies.
- **Mock server** (right-click a collection → Mock Server…, ⇧⌘M) — one local port serves the whole collection:
  - **HTTP**: every request is a route (`GET /users/:id`) answering with its **examples** (Mock tab, or *Save as Example* on any response). Templating: `{{request.params.id}}`, `{{request.query.page}}`, `{{request.body.user.name}}`, fake data like `{{$randomEmail}}` / `{{$uuid}}`.
  - **Rules**: answer with an example only *when* `query.status = active` (or a header / path param / body field; `*`, `!`, `/regex/`); pick one with `x-ping-example: <name>`; per-example delay.
  - **SSE** examples stream events on an interval (optionally looping) — great for live feeds and LLM-style token streams.
  - **WebSocket** routes: messages on connect, reply rules (`type=ping` → `{"type":"pong","n":{{message.n}}}`), echo, and **push** messages to connected clients from the Mock window.
  - **UDP** on the same port number with the same reply rules.
  - Falls back to the last real response from History, or forwards to the real API. CORS, local-network sharing, global latency, a live request log, and a switch to send Ping's own requests to the mock.
- **Copy as** cURL, JavaScript fetch, Python requests, HTTPie, raw HTTP, URL.
- **Runner**: right-click a collection or folder → Run… — runs every request with scripts and tests, stop-on-failure, delay.
- **Collection / folder settings**: shared headers, auth, variables and scripts.
- **Menu bar**: search any request and send it, quick-ping a URL, history with re-send / copy.
- **Your icons**: pick the app icon and the menu bar icon in Settings (⌘,), or upload your own image for either.
- **Terminal** (⌃\`) in the collection folder — `git pull`, `git push` without leaving the app.
- **Themes**: Cursor Dark, Ayu Light, Bruno Dark / Light, One Dark, Nord, GitHub Light — follow the system or pick one (⌘,).

## Files

```
my-api/
  ping.yml                  # collection: name + shared headers / auth / variables / scripts
  .env                      # {{process.env.KEY}}
  environments/stage.yml
  users/
    folder.yml              # folder defaults
    get-user.yml            # one request per file
```

App state (open collections, tabs, layout, environment per collection, theme, request history) lives in SQLite at `~/.ping/ping.db` (`PING_HOME` moves it).

## Shortcuts

⌘↩ send · ⌘S save · ⌘N new request · ⌘O open folder · ⌘P go to request · ⌘W close tab · ⌘1–9 tabs · ⇧⌘C copy as cURL · ⌘E environments · ⌘Y history · ⌃\` terminal · ⌘, settings

## Dev helpers

`Ping --selftest <folder>` (load + send everything), `--run <folder>` (runner), `--search <folder> <query…>`, `--dump <file>` (re-serialize), `--convert-scripts <folder> [--dry]`.

## Credits

Scripts run on [QuickJS-ng](https://github.com/quickjs-ng/quickjs) (MIT, vendored in `Sources/CQuickJS`). YAML via [Yams](https://github.com/jpsim/Yams); terminal via [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).
