// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Drives the UML view of a built web map along a random but repeatable
// path (wheel and pinch zoom, panning, search jumps, layer switches, Fit)
// and reports how smooth it was: the gaps between animation frames, the
// count of frames slower than 50 and 100 ms, and the slowest frames with
// what was drawn at the time. Not a test: frame times depend on the
// machine, so it only prints numbers to compare before and after a change.
//
// The output holds only numbers and the names of the script's own actions:
// no names, keys or other content of the map, no error messages from the
// page (they could quote it) and not the map's path, so it can be shared
// from a confidential project. Nothing goes over the network.
//
//   node fuzz.js MAP_DIR [SEED] [STEPS] [CPU_SLOWDOWN]
//
// MAP_DIR is the folder of a built map (the one with index.html). The same
// seed walks the same path. CPU_SLOWDOWN (for example 4) slows Chromium's
// CPU down to stand in for a slower computer.

const path = require("path");
const { chromium } = require("@playwright/test");

async function main() {
  const [dir, seedArg, stepsArg, slowArg] = process.argv.slice(2);
  let seed = (Number(seedArg) || 1) >>> 0;
  const steps = Number(stepsArg) || 60;
  // xorshift32, so that a seed gives the same path every run.
  const rnd = () => { seed ^= seed << 13; seed >>>= 0; seed ^= seed >>> 17; seed ^= seed << 5; seed >>>= 0; return seed / 4294967296; };

  const browser = await chromium.launch(process.env.SDM_CHROMIUM ? { executablePath: process.env.SDM_CHROMIUM } : {});
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
  if (Number(slowArg) > 1) {
    const cdp = await page.context().newCDPSession(page);
    await cdp.send("Emulation.setCPUThrottlingRate", { rate: Number(slowArg) });
  }
  // Counted, not printed: an error message could quote the map's content.
  let pageErrors = 0;
  page.on("pageerror", () => { pageErrors++; });
  await page.goto("file://" + path.join(path.resolve(dir), "index.html"));
  await page.waitForFunction(() => window.SDM_UML && SDM_UML.stats().frame > 0);
  await page.waitForFunction(() => SDM_UML.stats().loading === 0, null, { timeout: 120000 });
  await page.evaluate(() => SDM_UML.loadSearch());
  await page.waitForFunction(() => SDM_UML.searchIndex() !== null);
  const count = await page.evaluate(() => SDM_UML.searchIndex().entries.length);
  const views = await page.locator("#uml-view-select option").count();
  const stage = await page.locator("#uml").boundingBox();
  const fit = await page.evaluate(() => SDM_UML.stats().camera.k);

  await page.evaluate(() => {
    window.__frames = [];
    let last = performance.now();
    (function frame(t) {
      const s = SDM_UML.stats();
      window.__frames.push({ gap: t - last, zoom: s.camera.k, boxes: s.boxes, edges: s.edges, diagrams: s.diagrams, loading: s.loading, action: window.__action });
      last = t;
      requestAnimationFrame(frame);
    })(performance.now());
  });

  for (let i = 0; i < steps; i++) {
    const deep = Math.log2((await page.evaluate(() => SDM_UML.stats().camera.k)) / fit);
    const r = rnd();
    const action = r < 0.35 ? "wheel in" : r < 0.55 ? (deep > 1 ? "wheel out" : "wheel in") : r < 0.65 ? "pinch" : r < 0.77 ? "pan" : r < 0.87 ? "jump" : r < 0.93 ? "view" : "fit";
    await page.evaluate((a) => { window.__action = a; }, action);
    const x = stage.x + 50 + rnd() * (stage.width - 100), y = stage.y + 50 + rnd() * (stage.height - 100);
    if (action === "wheel in" || action === "wheel out") {
      await page.mouse.move(x, y);
      const n = 5 + Math.floor(rnd() * 30), delta = (50 + rnd() * 250) * (action === "wheel in" ? -1 : 1), wait = 8 + Math.floor(rnd() * 40);
      for (let j = 0; j < n; j++) { await page.mouse.wheel(0, delta); await page.waitForTimeout(wait); }
    } else if (action === "pinch") {
      await page.mouse.move(x, y);
      await page.keyboard.down("Control");
      const sign = rnd() < 0.6 ? -1 : 1;
      for (let j = 0; j < 40; j++) { await page.mouse.wheel(0, sign * (5 + rnd() * 20)); await page.waitForTimeout(8); }
      await page.keyboard.up("Control");
    } else if (action === "pan") {
      await page.mouse.move(x, y);
      await page.mouse.down();
      const dx = (rnd() - 0.5) * 1200, dy = (rnd() - 0.5) * 800;
      for (let j = 1; j <= 25; j++) { await page.mouse.move(x + dx * j / 25, y + dy * j / 25); await page.waitForTimeout(12); }
      await page.mouse.up();
    } else if (action === "jump") {
      const n = Math.floor(rnd() * count);
      await page.evaluate((n) => new Promise((done) => { const p = SDM_UML.place(n); SDM_UML.flyTo(p[0], p[1], done); setTimeout(done, 3000); }), n);
    } else if (action === "view") {
      if (views > 1) {
        const names = await page.locator("#uml-view-select option").allTextContents();
        const name = names[Math.floor(rnd() * names.length)];
        await page.evaluate((v) => new Promise((done) => SDM_UML.switchView(v, done)), name);
      }
    } else {
      await page.click("#uml-fit");
    }
    await page.waitForTimeout(100 + rnd() * 400);
  }
  await page.waitForTimeout(1500);

  const frames = await page.evaluate(() => window.__frames);
  const slower = (ms) => frames.filter((f) => f.gap > ms).length;
  console.log(`frames ${frames.length}, slower than 34 ms: ${slower(34)}, 50 ms: ${slower(50)}, 100 ms: ${slower(100)}, page errors: ${pageErrors}`);
  for (const f of frames.slice().sort((a, b) => b.gap - a.gap).slice(0, 10)) {
    console.log(`  ${f.gap.toFixed(0).padStart(6)} ms  ${String(f.action).padEnd(9)} zoom ${Math.log2(f.zoom / fit).toFixed(1).padStart(5)} doublings over Fit, ` +
      `boxes ${f.boxes}, edges ${f.edges}, diagrams ${f.diagrams}, loading ${f.loading}`);
  }
  await browser.close();
}

if (!process.argv[2]) {
  console.error("usage: node fuzz.js MAP_DIR [SEED] [STEPS] [CPU_SLOWDOWN]");
  process.exit(2);
}

// Only the kind of a failure: Playwright's messages name the page's path.
main().catch((e) => { console.error("fuzz failed: " + (e && e.name ? e.name : "error")); process.exit(1); });
