// SPDX-License-Identifier: GPL-3.0-only
// Plays a page made by tools/mkweb.py in headless Chromium or Firefox:
//   node tests/browser.mjs PAGE.html OUTDIR STEP...
// Steps: click starts the PC, 3000 waits (ms), ArrowLeft presses a key,
// +ArrowLeft / -ArrowLeft hold and release it, "move 30 -10" moves the mouse,
// "button 1" / "button 0" holds and releases it, @name takes a picture,
// "=expression" prints a value, "?expression" waits until it is true, quit
// ends the browser and starts it again with what it has stored.
// BROWSER=firefox selects Firefox; CHROMIUM and FIREFOX may name the programs.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const [page, out, ...steps] = process.argv.slice(2);
const address = page.startsWith("http") ? page : "file://" + resolve(page);
const firefox = process.env.BROWSER === "firefox";
const profile = mkdtempSync(join(tmpdir(), "browser-"));
const sleep = ms => new Promise(r => setTimeout(r, ms));
let failed = false, browser;
function fail(...text) { failed = true; console.log("ERROR", ...text); }
// things the browsers ask for by themselves are not requests of the page
function loaded(url) { if (!/^(file|data|blob|about):/.test(url) && !url.startsWith(address)) fail("page loads", url); }

async function launch(program, args, pattern) {
  browser = spawn(program, args, { stdio: ["ignore", "ignore", "pipe"] });
  const url = await new Promise((ok, bad) => {
    let text = "";
    browser.stderr.on("data", d => { text += d; const m = text.match(pattern); if (m) ok(m[0]); });
    browser.on("exit", () => bad(new Error(program + " ended: " + text)));
    browser.on("error", bad);
  });
  return url;
}

async function connect(url, event) {
  const ws = new WebSocket(url);
  await new Promise((ok, bad) => { ws.onopen = ok; ws.onerror = () => bad(new Error("no connection to " + url)); });
  const waiting = new Map();
  let id = 0;
  ws.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); } else if (m.method) event(m);
  };
  return async (method, params = {}, more = {}) => {
    const reply = await new Promise(ok => {
      waiting.set(++id, ok);
      ws.send(JSON.stringify({ id, method, params, ...more }));
    });
    if (reply.error) throw new Error(method + ": " + (reply.message ?? reply.error.message));
    return reply.result;
  };
}

async function chromium() {
  const url = await launch(process.env.CHROMIUM ?? "chromium",
    ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--window-size=1100,950",
     "--no-first-run", "about:blank"], /ws:\/\/\S+/);
  const raw = await connect(url, m => {
    if (m.method === "Runtime.exceptionThrown")
      fail(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === "Network.requestWillBeSent") loaded(m.params.request.url);
  });
  const { targetId } = await raw("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await raw("Target.attachToTarget", { targetId, flatten: true });
  const send = (method, params) => raw(method, params, { sessionId });
  for (const domain of ["Page", "Runtime", "Network"]) await send(domain + ".enable");
  return {
    open: () => send("Page.navigate", { url: address }),
    async evaluate(expression) {
      const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description);
      return r.result.value;
    },
    key: (code, down) => send("Input.dispatchKeyEvent", { type: down ? "rawKeyDown" : "keyUp", code, key: code }),
    async click(x, y) {
      for (const type of ["mousePressed", "mouseReleased"])
        await send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
    },
    mouse: (x, y, type) => send("Input.dispatchMouseEvent", {
      type: { move: "mouseMoved", down: "mousePressed", up: "mouseReleased" }[type], x, y,
      button: type === "move" ? "none" : "left", buttons: type === "down" ? 1 : 0, clickCount: type === "move" ? 0 : 1 }),
    picture: async () => (await send("Page.captureScreenshot")).data,
    quit: () => raw("Browser.close"),
  };
}

async function fox() {
  const url = await launch(process.env.FIREFOX ?? "firefox",
    ["--headless", "--no-remote", "--profile", profile, "--remote-debugging-port=0", "--width=1100", "--height=950"],
    /ws:\/\/\S+/);
  const send = await connect(url + "/session", m => {
    if (m.method === "log.entryAdded" && m.params.type === "javascript" && m.params.level === "error") fail(m.params.text);
    if (m.method === "network.beforeRequestSent") loaded(m.params.request.url);
  });
  await send("session.new", { capabilities: {} });
  // a tab of our own: the first one shows a privileged page of Firefox
  const { context } = await send("browsingContext.create", { type: "tab" });
  await send("session.subscribe", { events: ["log.entryAdded", "network.beforeRequestSent"], contexts: [context] });
  // WebDriver names the special keys by private characters
  const special = { Enter: "\uE007", ShiftLeft: "\uE008", Escape: "\uE00C", Space: " ", ArrowLeft: "\uE012",
                    ArrowUp: "\uE013", ArrowRight: "\uE014", ArrowDown: "\uE015", Semicolon: ";", Period: "." };
  const act = (type, id, actions, more) => send("input.performActions", { context, actions: [{ type, id, actions, ...more }] });
  return {
    open: () => send("browsingContext.navigate", { context, url: address, wait: "complete" }),
    async evaluate(expression) {
      const r = await send("script.evaluate",
        { expression: `Promise.resolve(${expression}).then(v => JSON.stringify(v))`, target: { context }, awaitPromise: true });
      if (r.type === "exception") throw new Error(r.exceptionDetails.text);
      return r.result.value === undefined ? undefined : JSON.parse(r.result.value);
    },
    key: (code, down) => act("key", "k", [{ type: down ? "keyDown" : "keyUp",
      value: special[code] ?? code.replace(/^(Key|Digit)/, "").toLowerCase() }]),
    click: (x, y) => act("pointer", "m", [{ type: "pointerMove", x: Math.round(x), y: Math.round(y) },
      { type: "pointerDown", button: 0 }, { type: "pointerUp", button: 0 }]),
    mouse: (x, y, type) => act("pointer", "m", [{ move: { type: "pointerMove", x: Math.round(x), y: Math.round(y) },
      down: { type: "pointerDown", button: 0 }, up: { type: "pointerUp", button: 0 } }[type]]),
    picture: async () => (await send("browsingContext.captureScreenshot", { context })).data,
    quit: () => send("browser.close"),
  };
}

async function start() {
  const b = await (firefox ? fox() : chromium());
  await b.open();
  await sleep(700);
  return b;
}
async function end(b) {
  browser.removeAllListeners("exit");
  const gone = browser.exitCode !== null ? null : new Promise(ok => browser.on("exit", ok));
  if (b) b.quit().catch(() => {}); else browser.kill();
  const timer = setTimeout(() => browser.kill("SIGKILL"), 10000);
  await gone;
  clearTimeout(timer);
}

let b, at = [0, 0];
try {
  b = await start();
  for (const step of steps) {
    const rest = step.slice(1);
    if (step === "click") {
      await b.click(...at = await b.evaluate("(r => [r.x + r.width / 2, r.y + r.height / 2])(document.getElementById('screen').getBoundingClientRect())"));
    } else if (/^move /.test(step)) {
      const [, x, y] = step.split(" ");
      at = [at[0] + +x, at[1] + +y];
      await b.mouse(...at, "move");
    } else if (/^button /.test(step)) await b.mouse(...at, step.endsWith("1") ? "down" : "up");
    else if (step === "quit") { await end(b); b = null; b = await start(); }
    else if (/^\d+$/.test(step)) await sleep(+step);
    else if (step[0] === "@") writeFileSync(join(out, rest + ".png"), Buffer.from(await b.picture(), "base64"));
    else if (step[0] === "=") console.log(JSON.stringify(await b.evaluate(rest)));
    else if (step[0] === "?") {
      const limit = Date.now() + 60000;
      while (!await b.evaluate(rest)) {
        if (Date.now() > limit) throw new Error("waited in vain for " + rest);
        await sleep(100);
      }
    } else if (step[0] === "+") await b.key(rest, true);
    else if (step[0] === "-") await b.key(rest, false);
    else { await b.key(step, true); await sleep(60); await b.key(step, false); await sleep(60); }
  }
} finally {
  if (browser) await end(b);
  rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
}
process.exit(failed ? 1 : 0);
