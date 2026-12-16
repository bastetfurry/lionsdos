// SPDX-License-Identifier: GPL-3.0-only
// Plays a page made by tools/mkweb.py in headless Chromium:
//   node tests/browser.mjs PAGE.html OUTDIR STEP...
// Steps: 3000 waits (ms), ArrowLeft presses a key, +ArrowLeft / -ArrowLeft hold
// and release it, @name takes a picture, "=expression" prints a value.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const [page, out, ...steps] = process.argv.slice(2);
const profile = mkdtempSync(join(tmpdir(), "browser-"));
const browser = spawn(process.env.CHROMIUM ?? "chromium",
  ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--window-size=1100,950",
   "--no-first-run", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
const sleep = ms => new Promise(r => setTimeout(r, ms));
let failed = false;
try {
  const url = await new Promise((ok, bad) => {
    let text = "";
    browser.stderr.on("data", d => { text += d; const m = text.match(/ws:\/\/\S+/); if (m) ok(m[0]); });
    browser.on("exit", () => bad(new Error("Chromium ended: " + text)));
    browser.on("error", bad);
  });
  const ws = new WebSocket(url);
  await new Promise((ok, bad) => { ws.onopen = ok; ws.onerror = bad; });
  let id = 0, session;
  const waiting = new Map();
  ws.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); }
    if (m.method === "Runtime.exceptionThrown") {
      failed = true;
      console.log("ERROR", m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    }
    if (m.method === "Network.requestWillBeSent" && !/^(file|data|blob):/.test(m.params.request.url)) {
      failed = true;
      console.log("ERROR page loads", m.params.request.url);
    }
  };
  const send = async (method, params = {}) => {
    const reply = await new Promise(ok => {
      waiting.set(++id, ok);
      ws.send(JSON.stringify({ id, method, params, sessionId: session }));
    });
    if (reply.error) throw new Error(method + ": " + reply.error.message);
    return reply.result;
  };
  const { targetId } = await send("Target.createTarget", { url: "about:blank" });
  session = (await send("Target.attachToTarget", { targetId, flatten: true })).sessionId;
  const evaluate = async expression => {
    const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description);
    return r.result.value;
  };
  const key = (code, type) => send("Input.dispatchKeyEvent", { type, code, key: code });
  const picture = async name => writeFileSync(join(out, name + ".png"),
    Buffer.from((await send("Page.captureScreenshot")).data, "base64"));
  for (const domain of ["Page", "Runtime", "Network"]) await send(domain + ".enable");
  await send("Page.navigate", { url: "file://" + resolve(page) });
  await sleep(700);
  for (const step of steps) {
    if (step === "click") {
      const [x, y] = await evaluate("(r => [r.x + r.width / 2, r.y + r.height / 2])(document.getElementById('screen').getBoundingClientRect())");
      for (const type of ["mousePressed", "mouseReleased"])
        await send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
    } else if (/^\d+$/.test(step)) await sleep(+step);
    else if (step[0] === "@") await picture(step.slice(1));
    else if (step[0] === "=") console.log(JSON.stringify(await evaluate(step.slice(1))));
    else if (step[0] === "+") await key(step.slice(1), "rawKeyDown");
    else if (step[0] === "-") await key(step.slice(1), "keyUp");
    else { await key(step, "rawKeyDown"); await sleep(60); await key(step, "keyUp"); await sleep(60); }
  }
  ws.close();
} finally {
  browser.removeAllListeners("exit");
  const gone = new Promise(ok => browser.on("exit", ok));
  browser.kill();
  await gone;
  rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
}
process.exit(failed ? 1 : 0);
