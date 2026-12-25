// Idle Bridge: lets the Claude app work inside Idle Pro on your iPad.
//
//   Claude (claude.ai, the Claude app) ──MCP──▶ https://<worker>/mcp/<secret>
//                                                      │  (a Durable Object per secret)
//   Idle Pro on the iPad ◀──────WebSocket────── wss://<worker>/app/<secret>
//
// Claude calls a tool (read_file, run_file…); the bridge sends it to Idle over the WebSocket that
// Idle keeps open, waits for the answer and gives it back to Claude. The secret in the address is
// the key: only who knows it can reach your Idle. Nothing is stored: the bridge only passes messages.
// It also tells Idle which AI is connected (the clientInfo of initialize: Claude, ChatGPT, Gemini…), so the
// app shows its logo and its colors by itself.

import { DurableObject } from "cloudflare:workers";

const VERSION = "1.2.1";
const PROTOCOLS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
const CALL_TIMEOUT_MS = 120_000;

const INSTRUCTIONS = `These tools work inside Idle Pro, a code editor for iPad that looks and works like VS Code.
Python runs in Pyodide (CPython in WebAssembly): input() works, the files of the open folder can be read and written,
numpy/pandas/matplotlib are available, pure-Python packages can be installed. No subprocesses, no raw sockets.
It also runs .js files (like node), .sql files (SQLite) and Jupyter notebooks (.ipynb), and has an integrated
browser you can drive with the browser_ tools (open the user's web pages, read them, take screenshots, run JavaScript).
Start with get_open_file or list_files to see what the user is working on. Prefer edit_file for small changes,
then run the code (run_file or run_python) to check it works. The user sees every change live in the editor
and can undo it. The user is often a student: explain clearly, in the user's language.`;

const str = (description) => ({ type: "string", ...(description ? { description } : {}) });
const obj = (properties = {}, required = []) => ({ type: "object", properties, required });
const READ = { readOnlyHint: true, destructiveHint: false, openWorldHint: false };
const WRITE = { readOnlyHint: false, destructiveHint: false, openWorldHint: false };

const TOOLS = [
  { name: "list_files", title: "List files", description: "List every file of the folder open in Idle Pro.",
    inputSchema: obj(), annotations: READ },
  { name: "read_file", title: "Read file", description: "Read a text file of the folder.",
    inputSchema: obj({ path: str("Path in the folder, like main.py or src/app.py") }, ["path"]), annotations: READ },
  { name: "get_open_file", title: "Open file",
    description: "The file open in the editor: its path, its text, the cursor line and the selected text.",
    inputSchema: obj(), annotations: READ },
  { name: "get_problems", title: "Problems", description: "The last error of a run: file, line and message.",
    inputSchema: obj(), annotations: READ },
  { name: "get_terminal", title: "Terminal", description: "The last lines printed in the terminal.",
    inputSchema: obj({ lines: { type: "integer", description: "How many lines (default 80)" } }), annotations: READ },
  { name: "open_file", title: "Show file", description: "Show a file in the editor of Idle Pro, optionally at a line.",
    inputSchema: obj({ path: str(), line: { type: "integer" } }, ["path"]), annotations: READ },
  { name: "write_file", title: "Write file", description: "Create a file or replace all its text.",
    inputSchema: obj({ path: str(), content: str("The whole new text") }, ["path", "content"]),
    annotations: { ...WRITE, destructiveHint: true } },
  { name: "edit_file", title: "Edit file",
    description: "Replace one exact piece of text of a file (it must appear exactly once). Prefer this for small changes.",
    inputSchema: obj({ path: str(), old_text: str(), new_text: str() }, ["path", "old_text", "new_text"]),
    annotations: WRITE },
  { name: "delete_file", title: "Delete file", description: "Delete a file of the folder (the user can undo it).",
    inputSchema: obj({ path: str() }, ["path"]), annotations: { ...WRITE, destructiveHint: true } },
  { name: "run_file", title: "Run file",
    description: "Run a .py, .js or .sql file of the folder like the Run button, and get what it printed. Programs that wait for input() are stopped after 60 seconds.",
    inputSchema: obj({ path: str() }, ["path"]), annotations: WRITE },
  { name: "run_python", title: "Run Python",
    description: "Run a piece of Python in a scratch kernel (variables are kept between calls). Returns the output, the value of the last line and any matplotlib figures as images.",
    inputSchema: obj({ code: str() }, ["code"]), annotations: WRITE },
  { name: "browser_open", title: "Open in browser",
    description: "Open a web page in the integrated browser of Idle Pro (an http(s) address, or a file of the folder like index.html) and wait for it to load.",
    inputSchema: obj({ url: str("https://… or a path of the folder, like site/index.html") }, ["url"]), annotations: READ },
  { name: "browser_read", title: "Read browser page",
    description: "The page open in the integrated browser: title, address, console errors and the text of the page.",
    inputSchema: obj(), annotations: READ },
  { name: "browser_screenshot", title: "Browser screenshot", description: "A screenshot of the page open in the integrated browser.",
    inputSchema: obj(), annotations: READ },
  { name: "browser_run_js", title: "Run JavaScript in page",
    description: "Run JavaScript in the page open in the integrated browser (click buttons, fill forms, read the DOM) and get its result.",
    inputSchema: obj({ code: str("JavaScript; the value of the last expression is returned") }, ["code"]), annotations: WRITE },
];

const SECRET = /^[A-Za-z0-9_-]{24,128}$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const [, kind, secret] = url.pathname.split("/");
    if ((kind === "mcp" || kind === "app") && SECRET.test(secret || "")) {
      const stub = env.BRIDGE.get(env.BRIDGE.idFromName(secret));
      return stub.fetch(request);
    }
    if (url.pathname === "/" || url.pathname === "") {
      return new Response(`Idle Bridge ${VERSION} is running.\n\nIn Idle Pro: the AI button › “Use in the … app (MCP)”, paste this address.\n`,
        { headers: { "content-type": "text/plain; charset=utf-8" } });
    }
    return new Response("Not found", { status: 404 });
  },
};

export class Bridge extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.pending = new Map();      // call id → {resolve, timer}
    this.seq = 0;
    // Idle pings every 25 s: answered without waking the object up
    this.ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  async fetch(request) {
    const url = new URL(request.url);
    const kind = url.pathname.split("/")[1];
    if (kind === "app") return this.connectApp(request);
    return this.mcp(request);
  }

  // ---- Idle Pro connects here (and stays connected while the app is open)

  connectApp(request) {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected a WebSocket", { status: 426 });
    }
    // one Idle at a time: a new connection replaces the old one
    for (const old of this.ctx.getWebSockets()) {
      try { old.close(4000, "Replaced by a new connection"); } catch (e) {}
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ at: Date.now() });      // kept while the object sleeps: tells the newest one
    return new Response(null, { status: 101, webSocket: client });
  }

  app() {
    // A connection closed here stays in the list until the iPad answers, and an app that was closed or replaced by a
    // new build never does: only the open ones count (readyState 1), and the newest wins (the list has no order)
    const at = (ws) => { try { return ws.deserializeAttachment()?.at || 0; } catch (e) { return 0; } };
    const open = this.ctx.getWebSockets().filter((ws) => ws.readyState === 1);
    return open.sort((a, b) => at(b) - at(a))[0] || null;
  }

  async webSocketMessage(ws, message) {
    if (typeof message !== "string" || message === "ping") return;
    let m;
    try { m = JSON.parse(message); } catch (e) { return; }
    if (m.type === "hello") {
      ws.serializeAttachment({ folder: String(m.folder || ""), since: Date.now() });
      // the app says which tools it has (new versions of Idle Pro add tools without a new bridge)
      if (Array.isArray(m.tools) && m.tools.length) {
        const tools = m.tools.filter((t) => t && typeof t.name === "string" && t.inputSchema);
        if (tools.length) await this.ctx.storage.put("tools", tools);
      }
      if (typeof m.instructions === "string" && m.instructions.trim()) {
        await this.ctx.storage.put("instructions", m.instructions);
      }
      ws.send(JSON.stringify({ type: "welcome", version: VERSION }));
      const last = await this.ctx.storage.get("lastClient");
      if (last) ws.send(JSON.stringify({ type: "client", ...last }));
      return;
    }
    if (m.type === "result" && this.pending.has(m.id)) {
      const p = this.pending.get(m.id);
      this.pending.delete(m.id);
      clearTimeout(p.timer);
      p.resolve(m);
    }
  }

  async webSocketClose(ws, code, reason) {
    try { ws.close(code, reason); } catch (e) {}
  }

  async webSocketError(ws) {
    try { ws.close(1011, "error"); } catch (e) {}
  }

  callApp(name, args, client) {
    const ws = this.app();
    if (!ws) {
      return Promise.resolve({
        isError: true,
        text: "Idle Pro isn't connected. Ask the user to open Idle Pro on the iPad (the connector must be on in its AI panel) and try again.",
      });
    }
    const id = `c${Date.now().toString(36)}${(this.seq++).toString(36)}`;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve({ isError: true, text: "Idle Pro didn't answer in time (the app may be in the background)." });
      }, CALL_TIMEOUT_MS);
      this.pending.set(id, { resolve, timer });
      try {
        ws.send(JSON.stringify({ type: "call", id, name, args: args || {}, ...(client ? { client } : {}) }));
      } catch (e) {
        clearTimeout(timer);
        this.pending.delete(id);
        resolve({ isError: true, text: "Couldn't reach Idle Pro: " + String(e) });
      }
    });
  }

  // the tools of the app (as it said the last time it connected), or the first ones
  async tools() {
    const saved = await this.ctx.storage.get("tools");
    return Array.isArray(saved) && saved.length ? saved : TOOLS;
  }

  // ---- The MCP server (Streamable HTTP, JSON responses)

  async mcp(request) {
    if (request.method === "GET") {
      // no server-to-client stream: every answer comes in the response of its request
      return new Response("Method Not Allowed", { status: 405, headers: { Allow: "POST" } });
    }
    if (request.method === "DELETE") return new Response(null, { status: 204 });
    if (request.method !== "POST") return new Response("Method Not Allowed", { status: 405 });

    let body;
    try { body = await request.json(); } catch (e) {
      return json(rpcError(null, -32700, "Parse error"), 400);
    }
    const batch = Array.isArray(body);
    const messages = batch ? body : [body];
    const replies = [];
    // who is calling: the session given at initialize (Mcp-Session-Id), else the last AI that connected
    const ctx = { sid: request.headers.get("Mcp-Session-Id"), ua: request.headers.get("User-Agent") || "", newSid: null };
    for (const msg of messages) {
      const r = await this.handle(msg, ctx);
      if (r) replies.push(r);
    }
    const headers = ctx.newSid ? { "Mcp-Session-Id": ctx.newSid } : {};
    if (!replies.length) return new Response(null, { status: 202, headers });
    return json(batch ? replies : replies[0], 200, headers);
  }

  // ---- Which AI is connected (Claude, ChatGPT, Gemini…): from the clientInfo of initialize

  async rememberClient(ctx, info) {
    const client = {
      name: String((info && info.name) || "").slice(0, 80),
      title: String((info && info.title) || "").slice(0, 80),
      version: String((info && info.version) || "").slice(0, 40),
      ua: String(ctx.ua || "").slice(0, 160),
      at: Date.now(),
    };
    const sid = crypto.randomUUID();
    ctx.newSid = sid;
    const clients = (await this.ctx.storage.get("clients")) || {};
    clients[sid] = client;
    // only the last 20 sessions are kept
    const ids = Object.keys(clients).sort((a, b) => clients[b].at - clients[a].at);
    for (const id of ids.slice(20)) delete clients[id];
    await this.ctx.storage.put("clients", clients);
    await this.ctx.storage.put("lastClient", client);
    const ws = this.app();
    if (ws) {
      try { ws.send(JSON.stringify({ type: "client", ...client })); } catch (e) {}
    }
  }

  async clientOf(ctx) {
    if (ctx.sid) {
      const clients = (await this.ctx.storage.get("clients")) || {};
      if (clients[ctx.sid]) return clients[ctx.sid];
    }
    return (await this.ctx.storage.get("lastClient")) || null;
  }

  async handle(msg, ctx) {
    if (!msg || msg.jsonrpc !== "2.0" || typeof msg.method !== "string") {
      return msg && msg.id !== undefined ? rpcError(msg.id, -32600, "Invalid Request") : null;
    }
    const isNotification = msg.id === undefined || msg.id === null;
    const params = msg.params || {};
    switch (msg.method) {
      case "initialize": {
        await this.rememberClient(ctx, params.clientInfo);
        const asked = params.protocolVersion;
        return rpcResult(msg.id, {
          protocolVersion: PROTOCOLS.includes(asked) ? asked : PROTOCOLS[0],
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "idle-pro", title: "Idle Pro", version: VERSION },
          instructions: (await this.ctx.storage.get("instructions")) || INSTRUCTIONS,
        });
      }
      case "ping":
        return rpcResult(msg.id, {});
      case "tools/list":
        return rpcResult(msg.id, { tools: await this.tools() });
      case "tools/call": {
        const name = params.name;
        const known = await this.tools();
        if (!known.some((t) => t.name === name)) return rpcError(msg.id, -32602, `Unknown tool: ${name}`);
        const client = await this.clientOf(ctx);
        const r = await this.callApp(name, params.arguments,
          client ? { name: client.name, title: client.title, version: client.version, ua: client.ua } : null);
        const content = [{ type: "text", text: String(r.text ?? "") }];
        for (const img of (r.images || []).slice(0, 4)) {
          content.push({ type: "image", data: img, mimeType: img.startsWith("/9j/") ? "image/jpeg" : "image/png" });
        }
        return rpcResult(msg.id, { content, isError: !!r.isError });
      }
      case "resources/list":
        return rpcResult(msg.id, { resources: [] });
      case "prompts/list":
        return rpcResult(msg.id, { prompts: [] });
      default:
        if (isNotification) return null;       // notifications/initialized, notifications/cancelled…
        return rpcError(msg.id, -32601, `Method not found: ${msg.method}`);
    }
  }
}

function rpcResult(id, result) { return { jsonrpc: "2.0", id, result }; }
function rpcError(id, code, message) { return { jsonrpc: "2.0", id, error: { code, message } }; }
function json(obj, status = 200, extra = {}) {
  return new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json", ...extra } });
}
