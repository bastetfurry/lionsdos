// SPDX-License-Identifier: GPL-3.0-only
// Runs the PC in a page. The page needs
//   <div id="screen" tabindex="0"><canvas></canvas><button id="power">...</button></div>
// and may have buttons with the ids sound, full, reset and forget (deletes what
// was saved), an element with the id saved for messages about saving, and any
// number of buttons with data-key="ArrowLeft" and so on (KeyboardEvent.code).
// A button with the id insert lets the player put a diskette image of their
// own into drive A: (a file dropped on the screen, too), one with the id eject
// takes it out, one with the id download saves it as it is now, an element
// with the id drive says what is in.
"use strict";
const $ = id => document.getElementById(id);
const screen_ = $("screen"), canvas = document.querySelector("canvas"), power = $("power");
const small = document.createElement("canvas");
let xt, audio, speaker, adlib, last = 0, owed = 0, muted = false;
let held = new Set();
let bios, xub, vga, disk;                   // disk: as it was packed, plus what is saved

async function unpack(text) {
  const bytes = Uint8Array.from(atob(text), c => c.charCodeAt(0));
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

async function start() {
  if (xt || power.disabled) return;
  power.disabled = true;
  // must be created by the click, or the browser keeps it silent
  audio = new AudioContext();
  speaker = voice(1, 0.12);
  adlib = voice(2, 0.8);
  try {
    await wasm_bindgen({ module_or_path: await unpack(DATA.wasm) });
    bios = await unpack(DATA.bios);
    xub = await unpack(DATA.xub);
    vga = DATA.vga && await unpack(DATA.vga);
    disk = await unpack(DATA.disk);
    await openStore();
    boot();
  } catch (e) {
    power.textContent = "The PC did not start: " + e.message;
    throw e;
  }
}

function boot() {
  held.clear();
  const old = xt;
  if (old && floppy) floppy.bytes = old.floppy() ?? floppy.bytes;
  xt = new wasm_bindgen.Xt(bios, xub, disk, vga, DATA.turbo);
  if (old) old.free(); else requestAnimationFrame(tick);
  if (floppy) insertFloppy(floppy.bytes, floppy.name);   // a restart leaves it in, as on a PC
  speaker.rate = xt.speaker_rate();
  adlib.rate = xt.adlib_rate();
  // a CGA picture has some border around the 4:3 of the screen
  screen_.style.setProperty("--ratio", vga ? 4 / 3 : 1.3095);
  power.hidden = true;
  power.style.display = "none";
  last = performance.now();
  owed = 0;
  screen_.focus();
}

function tick(now) {
  requestAnimationFrame(tick);
  // after a pause (hidden tab, slow machine) time is lost, not caught up
  owed = Math.min(owed + now - last, 100);
  last = now;
  const ms = Math.floor(owed);
  if (ms < 1) return;
  owed -= ms;
  if (xt.booting()) {
    // nobody wants to watch the BIOS for 20 seconds
    for (const end = performance.now() + 30; xt.booting() && performance.now() < end;) xt.run(20);
    xt.speaker();
    xt.adlib();
  } else xt.run(ms);
  moveMouse(now);
  collect(now);
  const pixels = new Uint8ClampedArray(xt.frame());
  if (!xt.width || !xt.height) return;
  if (small.width !== xt.width || small.height !== xt.height) {
    small.width = xt.width;
    small.height = xt.height;
    // whole multiples, so that every pixel comes out the same size
    canvas.width = small.width * Math.ceil(1280 / small.width);
    canvas.height = small.height * Math.ceil(960 / small.height);
  }
  small.getContext("2d").putImageData(new ImageData(pixels, small.width), 0, 0);
  const g = canvas.getContext("2d");
  g.imageSmoothingEnabled = false;
  g.drawImage(small, 0, 0, canvas.width, canvas.height);
  play(speaker, xt.speaker());
  play(adlib, xt.adlib());
}

function voice(channels, volume) {
  const gain = audio.createGain();
  gain.gain.value = volume;
  const input = audio.createBiquadFilter();       // a speaker at rest is silent
  input.type = "highpass";
  input.frequency.value = 20;
  input.connect(gain).connect(audio.destination);
  return { channels, input, playAt: 0, rate: 0 };
}

function play(voice, samples) {
  const length = samples.length / voice.channels;
  if (!length || muted || audio.state !== "running") { if (length) voice.playAt = 0; return; }
  const buffer = audio.createBuffer(voice.channels, length, voice.rate);
  for (let c = 0; c < voice.channels; c++) {
    const data = buffer.getChannelData(c);
    for (let i = 0; i < length; i++) data[i] = samples[i * voice.channels + c];
  }
  const node = audio.createBufferSource();
  node.buffer = buffer;
  node.connect(voice.input);
  const t = audio.currentTime;
  if (voice.playAt < t || voice.playAt > t + 0.25) voice.playAt = t + 0.05;
  node.start(voice.playAt);
  voice.playAt += buffer.duration;
}

// ---- mouse: a click on the screen captures it, Esc releases it ----
const mouse = { captured: false, x: 0, y: 0, buttons: 0, changes: [], next: 0 };

function press(buttons) {
  if (buttons !== mouse.buttons) mouse.changes.push(mouse.buttons = buttons);
}

function moveMouse(now) {
  // a report takes 25 ms on the serial line
  const move = Math.abs(mouse.x) >= 1 || Math.abs(mouse.y) >= 1;
  if (now < mouse.next || (!move && !mouse.changes.length)) return;
  mouse.sent = mouse.changes.shift() ?? mouse.sent;
  const step = v => Math.max(-127, Math.min(127, Math.trunc(v)));
  const x = step(mouse.x), y = step(mouse.y);
  mouse.x -= x;
  mouse.y -= y;
  xt.mouse(x, y, (mouse.sent & 1) > 0, (mouse.sent & 2) > 0);
  mouse.next = now + 25;
}

if (DATA.mouse) {
  canvas.addEventListener("pointerdown", e => {
    e.preventDefault();
    screen_.focus();
    if (mouse.captured) return press(e.buttons);
    mouse.captured = true;
    // without a lock (touch screens) it still follows the pointer
    Promise.resolve(canvas.requestPointerLock?.()).catch(() => {});
  });
  canvas.addEventListener("pointerup", e => { if (mouse.captured) press(e.buttons); });
  canvas.addEventListener("pointermove", e => {
    if (!mouse.captured) return;
    // the driver counts 640 steps across the screen and 400 down
    mouse.x += e.movementX * 640 / canvas.clientWidth;
    mouse.y += e.movementY * 400 / canvas.clientHeight;
    press(e.buttons);
  });
  canvas.addEventListener("contextmenu", e => e.preventDefault());
  canvas.style.touchAction = "none";
  document.addEventListener("pointerlockchange", () => {
    if (!document.pointerLockElement) { mouse.captured = false; press(0); }
  });
}

// ---- saving: the sectors that the game has written, in IndexedDB ----
// One record for each changed sector, [game, number], and one with the number
// of the last change, [game, "turn"]. If somebody else (another tab) has moved
// that on, our disk is out of date and must not be mixed with theirs.
let store, turn = 0, quiet = 0, saving = false;
const unsaved = new Set();

function say(text) { if ($("saved")) $("saved").textContent = text; }
const done = request => new Promise((ok, bad) => {
  request.onsuccess = () => ok(request.result);
  request.onerror = () => bad(request.error);
});
const mine = () => IDBKeyRange.bound([DATA.id], [DATA.id, []]);

// Version 2: a first "Delete saved games" before any Power once made
// version 1 without the store; opening it again makes the store
function openDb() {
  const request = indexedDB.open("lionsdos", 2);
  request.onupgradeneeded = () => {
    if (!request.result.objectStoreNames.contains("sectors"))
      request.result.createObjectStore("sectors");
  };
  return done(request);
}

async function openStore() {
  try {
    store = await openDb();
    const sectors = store.transaction("sectors").objectStore("sectors");
    const [keys, values] = await Promise.all([done(sectors.getAllKeys(mine())), done(sectors.getAll(mine()))]);
    keys.forEach(([, n], i) => {
      if (n === "turn") turn = values[i]; else disk.set(values[i], n * 512);
    });
  } catch (e) {
    store = null;
    console.warn("No saving:", e);
    say("This browser keeps no saved games");
  }
}

function collect(now) {
  const written = xt.written();
  for (const n of written) {
    disk.set(xt.sector(n), n * 512);
    unsaved.add(n);
  }
  if (written.length) quiet = now;
  // DOS writes a file in several steps; wait until it has finished
  else if (unsaved.size && now - quiet > 400) save();
}

function save() {
  if (!store || saving || !unsaved.size) return;
  saving = true;
  const list = [...unsaved];
  let work;
  try {
    work = store.transaction("sectors", "readwrite");
  } catch (e) {                         // closed by the browser, say
    saving = false;
    store = null;
    return say("Not saved: " + e.message);
  }
  unsaved.clear();
  const sectors = work.objectStore("sectors");
  let theirs = false;
  sectors.get([DATA.id, "turn"]).onsuccess = e => {
    theirs = (e.target.result ?? 0) !== turn;
    if (theirs) return work.abort();
    for (const n of list) sectors.put(disk.slice(n * 512, n * 512 + 512), [DATA.id, n]);
    sectors.put(turn + 1, [DATA.id, "turn"]);
  };
  work.oncomplete = () => { turn++; saving = false; say("Saved in this browser"); };
  work.onabort = () => {
    saving = false;
    for (const n of list) unsaved.add(n);
    store = null;                       // the game goes on, but unsaved
    say(theirs ? "Not saved: the game is also open in another tab" : "Not saved: " + work.error?.message);
  };
}

// ---- diskettes from the player's computer, in drive A: ----
// What DOS writes on one stays in the page, also over Restart and Eject, until
// it is downloaded: the file on the player's computer is not changed.
let floppy = null;                      // { name, bytes } as it was put in
let ejected = null;                     // the last one taken out, to download

function insertFloppy(bytes, name) {
  if (xt && !xt.insert(bytes)) {
    floppy = null;
    showDrive(name + " is no diskette image: a .IMG file of 160 KB to 1.44 MB");
    return false;
  }
  floppy = { name, bytes };
  showDrive();
  return true;
}

function ejectFloppy() {
  if (floppy) ejected = { name: floppy.name, bytes: xt?.floppy() ?? floppy.bytes };
  floppy = null;
  if (xt) xt.eject();
  showDrive();
}

function downloadFloppy() {
  const disk = floppy ? { name: floppy.name, bytes: xt?.floppy() ?? floppy.bytes } : ejected;
  if (!disk) return;
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([disk.bytes], { type: "application/octet-stream" }));
  link.download = disk.name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}

function showDrive(text) {
  if ($("drive")) $("drive").textContent = text ?? (floppy ? "A: " + floppy.name : "A: empty");
  if ($("eject")) $("eject").disabled = !floppy;
  if ($("download")) $("download").disabled = !floppy && !ejected;
}

async function pick(file) {
  if (file) insertFloppy(new Uint8Array(await file.arrayBuffer()), file.name);
  screen_.focus();
}

if ($("insert")) {
  const chooser = Object.assign(document.createElement("input"),
    { type: "file", accept: ".img,.ima,.vfd,.flp,.dsk", hidden: true });
  chooser.onchange = () => { pick(chooser.files[0]); chooser.value = ""; };
  document.body.append(chooser);
  $("insert").onclick = () => chooser.click();
  screen_.addEventListener("dragover", e => e.preventDefault());
  screen_.addEventListener("drop", e => { e.preventDefault(); pick(e.dataTransfer.files[0]); });
  showDrive();
}
if ($("eject")) $("eject").onclick = () => { ejectFloppy(); screen_.focus(); };
if ($("download")) $("download").onclick = () => { downloadFloppy(); screen_.focus(); };

function key(code, down) {
  if (!xt || !xt.key(code, down)) return false;
  if (down) held.add(code); else held.delete(code);
  return true;
}
function releaseAll() {
  for (const code of [...held]) key(code, false);
}

power.onclick = start;
screen_.addEventListener("keydown", e => {
  if (e.target === power || e.metaKey) return;
  // the PC's keyboard repeats by itself
  if (e.repeat ? held.has(e.code) : key(e.code, true)) e.preventDefault();
});
screen_.addEventListener("keyup", e => { if (held.has(e.code)) { key(e.code, false); e.preventDefault(); } });
screen_.addEventListener("blur", releaseAll);
canvas.addEventListener("pointerdown", () => screen_.focus());
document.addEventListener("visibilitychange", () => {
  releaseAll();
  if (audio) document.hidden ? audio.suspend() : audio.resume();
  if (document.hidden && xt) save();
});
if ($("sound")) $("sound").onclick = e => {
  muted = !muted;
  e.target.textContent = "Sound: " + (muted ? "off" : "on");
  e.target.setAttribute("aria-pressed", !muted);
  screen_.focus();
};
if ($("full")) $("full").onclick = () => { screen_.requestFullscreen().catch(() => {}); screen_.focus(); };
if ($("reset")) $("reset").onclick = () => { if (xt) { collect(0); boot(); } };
if ($("forget")) $("forget").onclick = async () => {
  if (!confirm("Delete the saved games of this page and start anew?")) return;
  const db = store ?? await openDb();
  store = null;                         // nothing more from the running PC
  const tx = db.transaction("sectors", "readwrite");
  tx.objectStore("sectors").delete(mine());
  await new Promise((ok, bad) => { tx.oncomplete = ok; tx.onerror = tx.onabort = () => bad(tx.error); });
  location.reload();
};
for (const b of document.querySelectorAll("button[data-key]")) {
  b.addEventListener("pointerdown", e => { e.preventDefault(); b.setPointerCapture(e.pointerId); key(b.dataset.key, true); });
  for (const end of ["pointerup", "pointercancel"]) b.addEventListener(end, () => key(b.dataset.key, false));
}
