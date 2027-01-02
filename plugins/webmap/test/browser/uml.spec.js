// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Opens each map in SDMAP_BROWSER_MAPS and checks that the UML view draws it
// cleanly at every zoom level: no script errors, text inside its boxes,
// boxes apart from each other, inner diagrams inside their parents. Some
// maps get extra checks by name:
//
//   * sample-app: search, details and Mermaid text
//   * hostile: names that try to break out of HTML, SVG or JavaScript
//   * large: the page keeps only a bounded part of a huge map in memory
//   * behaviours: the behaviours of beans, their grid and their flows
//   * pipelines: Java streams, Reactor Mono and Flux, and callbacks
//   * aspects: frames of cross-cutting behaviour in activities and sequences
//   * parallel: a sequence with code that runs in parallel
//   * branches: a sequence with branches, a loop and an error path
//   * frames: calls of each kind that an aspect intercepts
//   * namesakes: classes of the same name in one diagram
//   * effects: a method with more effects than its activity draws
//   * gaps: a method of which the analysis could not tell everything
//   * through: a bean that calls another one through classes that are no beans
//   * creations: an object created by a builder, as a block in the activity
//   * plain-java: the activity of a method of a class, without beans
//   * across-shop: flows that go on into the activities of other maps
//
// Screenshots of every step go to SDMAP_BROWSER_SCREENSHOTS.

const fs = require("fs");
const path = require("path");
const { test, expect } = require("@playwright/test");
const { renderProblems } = require("./checks.js");

const mapsDir = process.env.SDMAP_BROWSER_MAPS;
const shotsDir = process.env.SDMAP_BROWSER_SCREENSHOTS || path.join(__dirname, "test-results", "screenshots");

if (!mapsDir) throw new Error("set SDMAP_BROWSER_MAPS to the directory of the built maps");

const maps = fs
  .readdirSync(mapsDir)
  .filter((name) => fs.existsSync(path.join(mapsDir, name, "index.html")))
  .sort();

if (maps.length === 0) throw new Error("no maps in " + mapsDir);

// Lines of text joined back into one, each broken where it was wrapped.
const joined = (list) => list.join("");

// The limits the large map must stay under (see uml.js).
const MAX_DIAGRAMS = 200;
const MAX_LOADING = 6;
const MAX_BOXES = 4000;
const MAX_EDGES = 1500;
const MAX_SVG_NODES = 20000;

async function open(page, name) {
  const errors = [];
  page.on("console", (m) => { if (m.type() === "error" || m.type() === "warning") errors.push(m.type() + ": " + m.text()); });
  page.on("pageerror", (e) => errors.push("page error: " + e.message));
  page.on("dialog", (d) => { errors.push("dialog: " + d.message()); d.dismiss(); });
  await page.goto("file://" + path.join(path.resolve(mapsDir), name, "index.html"));
  await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
  await settle(page);
  return errors;
}

// Waits until the camera rests, no diagram is loading, also of another map,
// and no redraw is due. It asks uml.js rather than sleeping for its redraw
// delay (IDLE_MS):
// under load, Firefox fires that timer late, and a fixed sleep then read
// the picture before the last redraw.
async function settle(page) {
  await page.waitForFunction(() => {
    const s = SDMAP_UML.stats();
    return !s.flying && s.loading === 0 && !s.activities && !s.foreign && !s.redraw;
  }, null, { timeout: 60000 });
}

async function shot(page, name, step) {
  fs.mkdirSync(shotsDir, { recursive: true });
  const engine = page.context().browser().browserType().name();
  await page.screenshot({ path: path.join(shotsDir, engine + "-" + name + "-" + step + ".png") });
}

async function expectClean(page, where) {
  const problems = await page.evaluate(renderProblems, 20);
  expect(problems, where).toEqual([]);
}

async function loadSearch(page) {
  await page.evaluate(() => SDMAP_UML.loadSearch());
  await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
  return page.evaluate(() => SDMAP_UML.searchIndex().numbers);
}

// The element that the test flew to last, for `sayWhere`.
let flight = null;

// Flies to element n (its number in the search index), as a search hit does.
async function flyTo(page, n) {
  flight = n;
  const found = await page.evaluate((n) => new Promise((done) => {
    const place = SDMAP_UML.place(n);
    SDMAP_UML.flyTo(place[0], place[1], done);
  }), n);
  await settle(page);
  return found;
}

// What a test that waited in vain leaves in its output: where it flew to last, the state of
// the page, and whether the browser still draws pictures.
async function sayWhere(page, info) {
  const inTime = (answer) => Promise.race([answer, new Promise((done) => { setTimeout(() => done("no answer within 5 s"), 5000); })]);
  const ask = (what) => inTime(page.evaluate(what, flight).catch((e) => "no answer: " + e.message));
  const state = await ask((n) => {
    const index = SDMAP_UML.searchIndex(), at = index && n !== null ? index.numbers.indexOf(n) : -1;
    return { element: at < 0 ? null : index.entries[at], place: index && n !== null ? SDMAP_UML.place(n) : null, page: SDMAP_UML.stats(), visible: document.visibilityState };
  });
  const pictures = await ask(() => new Promise((done) => {
    let count = 0;
    const next = () => { count++; requestAnimationFrame(next); };
    requestAnimationFrame(next);
    setTimeout(() => done(count + " in one second"), 1000);
  }));
  console.log("waited in vain: " + JSON.stringify({ test: info.title, flight, state, pictures }));
}

test.beforeEach(() => { flight = null; });
test.afterEach(async ({ page }, info) => {
  if (/Timeout \d+ms exceeded|Test timeout/.test((info.error && info.error.message) || "")) await sayWhere(page, info);
});

// Elements spread over the whole index, the same ones every run.
function sample(count, numbers) {
  const step = Math.max(1, Math.floor(numbers.length / count));
  const picks = [];
  for (let i = 0; i < numbers.length && picks.length < count; i += step) picks.push(numbers[i]);
  return picks;
}

// The activities of a map in which something runs through a text or a box or
// covers one: an edge a step, a condition, what stands beside a step or the
// guard of an edge, and each of these another.
async function covered(page, name) {
  const files = ["f", "c"].flatMap((dir) => {
    const at = path.join(mapsDir, name, "uml", dir);
    return fs.existsSync(at) ? fs.readdirSync(at).sort().map((f) => (dir === "c" ? "c-" : "") + f.replace(".js", "")) : [];
  });
  const out = [];
  for (const h of files) {
    await page.waitForFunction((h) => SDMAP_UML.activityFiles(h)[h], h);
    out.push(...await page.evaluate((h) => SDMAP_UML.activityFiles()[h].flatMap((m) => {
      const lay = SDMAP_UML.activityLayout(h, m), found = {};
      const middle = (o) => [o.x - o.w / 2, o.y - o.h / 2, o.x + o.w / 2, o.y + o.h / 2];
      const corner = (o) => [o.x, o.y, o.x + o.w, o.y + o.h];
      const meet = (a, b) => a[0] < b[2] - 2 && b[0] < a[2] - 2 && a[1] < b[3] - 2 && b[1] < a[3] - 2;
      const steps = lay.nodes.map(middle), others = lay.objects.map(corner), texts = lay.texts.map(middle);
      const boxes = steps.concat(others, texts, lay.borders.map(corner));
      boxes.forEach((a, i) => boxes.slice(0, i).forEach((b) => { if (meet(a, b)) found["one covers another"] = true; }));
      lay.edges.forEach((e) => e.pts.slice(1).forEach((q, i) => {
        const o = e.pts[i], piece = [Math.min(o[0], q[0]) - 2, Math.min(o[1], q[1]) - 2, Math.max(o[0], q[0]) + 2, Math.max(o[1], q[1]) + 2];
        if (others.concat(texts).some((b) => meet(piece, b))) found["an edge runs through a text"] = true;
      }));
      return Object.keys(found).map((what) => h + " " + m + ": " + what);
    }), h));
  }
  return out;
}

for (const name of maps) {
  test.describe(name, () => {
    test("draws no line of an activity through a text or a box", async ({ page }) => {
      const errors = await open(page, name);
      expect(await covered(page, name)).toEqual([]);
      expect(errors).toEqual([]);
    });

    test("renders cleanly at every zoom level", async ({ page }) => {
      const errors = await open(page, name);
      await shot(page, name, "0-fit");
      await expectClean(page, "fit");
      // Fit shows the component diagram alone: the component and its
      // areas, but nothing inside the areas.
      expect(await page.locator("#uml g.inner g.inner").count(), "diagrams inside the areas at Fit").toBe(0);

      // Zoom into the middle of the world step by step.
      const start = await page.evaluate(() => SDMAP_UML.stats().camera);
      const size = page.viewportSize();
      const cx = start.x + size.width / 2 / start.k;
      const cy = start.y + size.height / 2 / start.k;
      for (let step = 1; step <= 6; step++) {
        const k = start.k * Math.pow(4, step);
        await page.evaluate(([x, y, k]) => SDMAP_UML.zoomTo(x, y, k), [cx - size.width / 2 / k, cy - size.height / 2 / k, k]);
        await settle(page);
        await expectClean(page, "zoom step " + step);
      }

      // Fly to elements all over the map, as a search would.
      const numbers = await loadSearch(page);
      let i = 0;
      for (const n of sample(25, numbers)) {
        expect(await flyTo(page, n), "fly to element " + n).toBe(true);
        await expectClean(page, "element " + n);
        if (i++ % 5 === 0) await shot(page, name, "1-element-" + n);
      }
      expect(errors).toEqual([]);
    });
  });
}

// What a click at points of the screen should select: for a sample of each
// kind of thing on screen (box, outline, port, member, the nodes and the
// background of behaviours, in the map and in the layer of opened nodes),
// a point where it is the topmost element, and what selecting it means.
// Runs in the page.
function selectableTargets(perKind) {
  const svg = document.getElementById("uml");
  const deep = document.getElementById("uml-deep");
  const stage = svg.closest("#uml-stage").getBoundingClientRect();
  const tools = document.getElementById("uml-tools").getBoundingClientRect();
  // The element a click at (x, y) acts on, as uml.js finds it.
  const topmost = (x, y) => {
    if (deep.style.display !== "none") {
      deep.classList.add("hit");
      const all = document.elementsFromPoint(x, y);
      deep.classList.remove("hit");
      for (const e of all) {
        if (e === svg) break;
        if (!deep.contains(e)) continue;
        for (let n = e; n && n !== deep; n = n.parentNode) if (n.__pick) return e;
      }
    }
    return document.elementFromPoint(x, y);
  };
  const out = {};
  const add = (kind, rects, owns, expected) => {
    if ((out[kind] = out[kind] || []).length >= 4 * perKind) return;
    for (const r of rects) {
      const x0 = Math.max(r.left, stage.left + 2), x1 = Math.min(r.right, stage.right - 2);
      const y0 = Math.max(r.top, stage.top + 2), y1 = Math.min(r.bottom, stage.bottom - 2);
      if (x1 - x0 < 2 || y1 - y0 < 2) continue;
      for (let i = 1; i < 6; i++) for (let j = 1; j < 6; j++) {
        // Whole pixels: Firefox moves a click at a fraction of a pixel to a
        // whole one, which can lie beside a small element.
        const x = Math.round(x0 + (x1 - x0) * i / 6), y = Math.round(y0 + (y1 - y0) * j / 6);
        if (x >= tools.left && x <= tools.right && y >= tools.top && y <= tools.bottom) continue;
        const top = topmost(x, y);
        // The dot that switches a behaviour between activity and sequence
        // selects nothing.
        if (top && top.closest && top.closest(".flow-switch")) continue;
        if (!owns(top)) continue;
        out[kind].push({ kind, x, y, expected });
        return;
      }
    }
  };
  const within = (e) => (t) => !!t && (t === e || e.contains(t));
  // The nearest pick around an element, as a click finds it.
  const pickAt = (t) => { for (let n = t; n && n !== svg && n !== deep; n = n.parentNode) if (n.__pick || n.__line || n.__box) return n.__pick || null; return null; };
  for (const e of svg.querySelectorAll("*")) {
    if (e.__box && e.tagName === "g") {
      const f = e.querySelector(":scope > rect.frame");
      // A click on a row of members selects the member, so only the box is
      // checked.
      if (f) add("box", [f.getBoundingClientRect()], (t) => within(f)(t), { h: e.__box.box.h });
    }
    if (e.__line && e.__line.member !== null && e.__line.member !== undefined) {
      // A member of a box's text is clicked in the middle of its row: the
      // glyphs of some fonts reach above it, into the row before.
      let rects = [e.getBoundingClientRect()];
      if (e.__line.row) {
        const m = e.getScreenCTM(), y = Number(e.getAttribute("y")), fs = parseFloat(getComputedStyle(e).fontSize);
        const top = new DOMPoint(0, y - 0.6 * fs).matrixTransform(m).y, bottom = new DOMPoint(0, y - 0.2 * fs).matrixTransform(m).y;
        rects = [{ left: rects[0].left, right: rects[0].right, top: top, bottom: bottom }];
      }
      add("member", rects, within(e), { h: e.__line.box.h, member: e.__line.member });
    }
    if (e.__port) add("port", [e.getBoundingClientRect()], within(e), { any: true });
    if (e.__outline) {
      const m = e.getScreenCTM();
      for (const c of e.__outline.boxes) {
        const p = new DOMPoint(c.rect[0], c.rect[1]).matrixTransform(m), q = new DOMPoint(c.rect[0] + c.rect[2], c.rect[1] + c.rect[3]).matrixTransform(m);
        add("outline", [{ left: p.x, top: p.y, right: q.x, bottom: q.y }], (t) => t === e, { h: c.h, member: null });
      }
    }
  }
  for (const e of [...svg.querySelectorAll("*"), ...deep.querySelectorAll("*")]) {
    if (e.tagName === "g" || e.tagName === "title") continue;
    const p = pickAt(e);
    if (!p) continue;
    const layer = deep.contains(e) ? "deep " : "";
    add(layer + (p.node === null ? "behaviour" : "node"), [e.getBoundingClientRect()], (t) => within(e)(t) && pickAt(t) === p, { element: p.element, node: p.node });
  }
  // Every perKind-th of each kind, spread over the screen.
  return Object.values(out).flatMap((all) => all.filter((_, i) => i % Math.max(1, Math.floor(all.length / perKind)) === 0).slice(0, perKind));
}

// Clicks the targets of selectableTargets one by one and expects each one's
// selection. A click redraws the picture (the selection is marked, its
// links drawn), so the targets are found anew before each click.
async function expectSelectable(page, where) {
  const clicked = [];
  for (let i = 0; ; i++) {
    const targets = await page.evaluate(selectableTargets, 4);
    if (i >= targets.length) break;
    const t = targets[i];
    clicked.push(t.kind);
    await page.mouse.click(t.x, t.y);
    const what = where + ": " + t.kind + " at " + Math.round(t.x) + "," + Math.round(t.y);
    if (t.expected.any) {
      expect(await page.evaluate(() => SDMAP_UML.selection()), what).not.toBe(null);
    } else if ("element" in t.expected) {
      // An element elsewhere is selected once the search index is loaded.
      await page.waitForFunction((e) => { const s = SDMAP_UML.selection(); return s && s.element === e; }, t.expected.element, { timeout: 15000 }).catch(() => {});
      const s = await page.evaluate(() => SDMAP_UML.selection());
      expect(s && { element: s.element, node: s.node }, what).toEqual(t.expected);
    } else if ("member" in t.expected) {
      const s = await page.evaluate(() => SDMAP_UML.selection());
      expect(s && { h: s.h, member: s.member }, what).toEqual(t.expected);
    } else {
      const s = await page.evaluate(() => SDMAP_UML.selection());
      expect(s && { h: s.h }, what).toEqual(t.expected);
    }
  }
  // A click never moves the camera; the tests wait for nothing to fly.
  expect(await page.evaluate(() => SDMAP_UML.stats().flying), where + ": flying after clicks").toBe(false);
  return clicked;
}

for (const name of maps) {
  test.describe(name + " selection", () => {
    test("selects what is shown at every zoom level with a click", async ({ page }) => {
      const errors = await open(page, name);
      const fit = await zoomOf(page);
      await loadSearch(page);
      // Into a point off the middle, where the diagrams differ from the
      // middle's, step by step.
      let clicked = 0;
      for (let step = 0; step < 10; step++) {
        clicked += (await expectSelectable(page, "zoom step " + step)).length;
        await page.evaluate(([fx, fy]) => {
          const c = SDMAP_UML.stats().camera, r = document.getElementById("uml-stage").getBoundingClientRect();
          const k = c.k * 1.8, px = r.width * fx, py = r.height * fy;
          SDMAP_UML.zoomTo(c.x + px / c.k - px / k, c.y + py / c.k - py / k, k);
        }, [0.4, 0.45]);
        await settle(page);
      }
      expect(clicked, "clicks").toBeGreaterThan(10);
      await expectMarkedOut(page, fit, "the last click");
      expect(errors).toEqual([]);
    });

    test("shows at every zoom level where the selection is", async ({ page }) => {
      const errors = await open(page, name);
      const fit = await zoomOf(page);
      await loadSearch(page);
      const numbers = await page.evaluate(() => SDMAP_UML.searchIndex().numbers);
      for (const n of sample(4, numbers)) {
        if (!(await flyTo(page, n))) continue;
        // Beside the selection, inside the box that holds it.
        await page.evaluate(() => { const c = SDMAP_UML.stats().camera; SDMAP_UML.zoomTo(c.x + 3000 / c.k, c.y, c.k); });
        await settle(page);
        await expectClean(page, "beside element " + n);
        await flyTo(page, n);
        await expectMarkedOut(page, fit, "element " + n);
        await expectHolderBehindClicks(page, "element " + n);
      }
      expect(errors).toEqual([]);
    });
  });
}

// Zooms out from the selection until the whole map fits (`fit`, its zoom): at
// each step the selection is marked, or the box drawn that holds it; beside the
// map, where nothing is drawn, neither is.
async function expectMarkedOut(page, fit, what) {
  for (let k = await zoomOf(page); k > fit; k = await zoomOf(page)) {
    const [boxes, marks, holders] = await page.evaluate(() => [
      SDMAP_UML.stats().boxes,
      document.querySelectorAll("#uml .selected, #uml-deep .selected").length,
      document.querySelectorAll("#uml rect.holds-selection").length,
    ]);
    expect([marks > 0, holders], what + " at zoom " + k / fit).toEqual(marks > 0 ? [true, 0] : [false, boxes > 0 ? 1 : 0]);
    await zoomIn(page, 0.3);
  }
}

// The frame of the box that stands for the selection lies in the map's own
// layer, where a fill as large as the drawn area does not stop the browser
// (see drawHolder), and takes no click from what it covers.
async function expectHolderBehindClicks(page, what) {
  const found = await page.evaluate(() => {
    const rect = document.querySelector("#uml rect.holds-selection");
    if (!rect) return null;
    const b = rect.getBoundingClientRect(), s = document.getElementById("uml").getBoundingClientRect();
    const x = (Math.max(b.left, s.left) + Math.min(b.right, s.right)) / 2, y = (Math.max(b.top, s.top) + Math.min(b.bottom, s.bottom)) / 2;
    return [rect.parentNode.getAttribute("class"), document.elementFromPoint(x, y).closest(".holds-selection") === null];
  });
  if (found) expect(found, what).toEqual(["camera", true]);
}

const zoomOf = (page) => page.evaluate(() => SDMAP_UML.stats().camera.k);

// Whether each box fully on screen shows a readable name: its small label
// fully there, or its text fully there and at least READABLE_PX high. A box
// whose header has faded out over its inner diagram counts as neither.
// The browser measures text boxes with rounding (a height of 9 can come
// back as 8.99998), so a height within MEASURE_PX of READABLE_PX counts.
const READABLE_PX = 9;
const MEASURE_PX = 0.01;
async function readableNames(page) {
  return page.evaluate((minPx) => {
    const screen = document.getElementById("uml").getBoundingClientRect();
    const out = {};
    for (const g of document.querySelectorAll("#uml g.box[data-h]")) {
      const f = g.querySelector(":scope > rect.frame").getBoundingClientRect();
      if (f.left < screen.left || f.top < screen.top || f.right > screen.right || f.bottom > screen.bottom) continue;
      const label = g.querySelector(":scope > g.tiny-label > text");
      const text = g.querySelector(":scope > g.text > text");
      const full = (t) => t && parseFloat(getComputedStyle(t).fillOpacity) >= 0.9;
      if (full(label) || (full(text) && text.getBoundingClientRect().height >= minPx)) out[g.getAttribute("data-h")] = true;
      else if (!label && !text && g.querySelector(":scope > g.inner")) out[g.getAttribute("data-h")] = null;
      else out[g.getAttribute("data-h")] = false;
    }
    return out;
  }, READABLE_PX - MEASURE_PX);
}

for (const name of maps) {
  test.describe(name, () => {
    test("keeps a name readable once it is, while zooming in", async ({ page }) => {
      const errors = await open(page, name);
      const start = await page.evaluate(() => SDMAP_UML.stats().camera);
      const size = page.viewportSize();
      const cx = start.x + size.width / 2 / start.k;
      const cy = start.y + size.height / 2 / start.k;
      let before = {};
      const lost = [];
      // Small steps, so that no level of detail is skipped.
      for (let step = 0; step <= 50; step++) {
        const k = start.k * Math.pow(1.15, step);
        await page.evaluate(([x, y, k]) => SDMAP_UML.zoomTo(x, y, k), [cx - size.width / 2 / k, cy - size.height / 2 / k, k]);
        await settle(page);
        const now = await readableNames(page);
        for (const h of Object.keys(now)) {
          if (before[h] === true && now[h] === false) lost.push("box " + h + " at zoom step " + step);
        }
        if (lost.length > 0) await shot(page, name, "names-lost-" + step);
        if (lost.length > 0) break;
        before = now;
      }
      expect(lost, "names that were readable and are not after zooming in").toEqual([]);
      expect(errors).toEqual([]);
    });

    test("draws every zoom level crisp once the camera rests", async ({ page, browserName }) => {
      const errors = await open(page, name);
      const start = await page.evaluate(() => SDMAP_UML.stats().camera);
      const size = page.viewportSize();
      const cx = start.x + size.width / 2 / start.k;
      const cy = start.y + size.height / 2 / start.k;
      const blurred = [];
      // Zoom factors between the steps of the level of detail, where fades
      // used to leave half transparent pictures.
      for (let step = 0; step <= 24; step++) {
        const k = start.k * Math.pow(1.37, step);
        await page.evaluate(([x, y, k]) => SDMAP_UML.zoomTo(x, y, k), [cx - size.width / 2 / k, cy - size.height / 2 / k, k]);
        await settle(page);
        const found = await page.evaluate((firefox) => {
          const svg = document.getElementById("uml");
          const c = SDMAP_UML.stats().camera;
          const out = [];
          // No scaled bitmap: no CSS transform left from moving.
          const moved = svg.closest("#uml-drawing").style.transform;
          if (moved) out.push("transform " + moved);
          // The drawing shows the camera itself: in Chromium as a
          // transform, in Firefox as the viewBox, without a transform that
          // Firefox would keep as a scaled bitmap.
          const t = svg.querySelector("g.camera").getAttribute("transform") || "";
          if (firefox) {
            const vb = svg.viewBox.baseVal;
            const off = (a, b) => Math.abs(a - b) > 1e-6 * Math.max(1, Math.abs(b));
            if (t) out.push("camera " + t);
            if (off(vb.x, c.x) || off(vb.y, c.y)) out.push("viewBox " + svg.getAttribute("viewBox"));
          } else if (!t.startsWith("scale(" + c.k + ")")) out.push("camera " + t);
          // Nothing half transparent.
          for (const n of svg.querySelectorAll("[fill-opacity], [stroke-opacity], [opacity]")) out.push("faded " + n.getAttribute("class"));
          return out.slice(0, 5);
        }, browserName === "firefox");
        if (found.length > 0) blurred.push("zoom step " + step + ": " + found.join(", "));
      }
      expect(blurred, "zoom levels not drawn crisp at rest").toEqual([]);
      expect(errors).toEqual([]);
    });
  });
}

test.describe("sample-app", () => {
  test.skip(!maps.includes("sample-app"), "no sample-app map");

  test("searches, shows details and Mermaid text", async ({ page }) => {
    const errors = await open(page, "sample-app");

    // The page shows the augmented view only: no choice of views or levels.
    await expect(page.locator("#uml-view-select")).toHaveCount(0);
    await expect(page.locator("#uml-levels")).toHaveCount(0);

    // A method of a class that no bean stands for.
    await page.fill("#uml-search", "toString");
    await page.locator("#uml-results li").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("toString()");
    await expect(page.locator("#uml text.selected")).toHaveCount(1);
    await expectClean(page, "method selected");
    await shot(page, "sample-app", "2-method");

    // A package: its diagram comes with Mermaid text.
    await page.fill("#uml-search", "io.sdmap.sample.owner");
    await page.locator("#uml-results li").first().click();
    await settle(page);
    await page.locator("#uml-panel .mermaid-toggle").click();
    await expect(page.locator("#uml-panel .mermaid-text")).toBeVisible();
    await expect(page.locator("#uml-panel .mermaid-text")).toContainText("classDiagram");
    await shot(page, "sample-app", "3-mermaid");

    // Links in the panel jump to the other end.
    const link = page.locator("#uml-panel a.jump").first();
    if (await link.count() > 0) {
      await link.click();
      await settle(page);
      await expectClean(page, "after jump");
    }

    // The component's interfaces: the HTTP API as a ball on the left, the
    // database and the configuration as sockets on the right, labelled
    // with their counts, each label in its measured width clear of its
    // shape and of the component's frame.
    await page.click("#uml-fit");
    await settle(page);
    await expect(page.locator("#uml g.port.provided")).toHaveCount(1);
    await expect(page.locator("#uml g.port.required")).toHaveCount(2);
    await expect(page.locator("#uml g.port.provided text")).toHaveText("HTTP API (4)");
    expect((await page.locator("#uml g.port.required text:not(.port-note)").allTextContents()).sort()).toEqual(["Configuration (3)", "Database (1)"]);
    const portProblems = await page.evaluate(() => {
      const problems = [];
      const frame = document.querySelector("#uml g.kind-component > rect.frame").getBoundingClientRect();
      for (const g of document.querySelectorAll("#uml g.port")) {
        const shape = g.querySelector(".ball, .socket").getBoundingClientRect();
        const label = g.querySelector("text").getBoundingClientRect();
        if (g.classList.contains("provided")) {
          if (!(label.right <= shape.left && shape.right <= frame.left)) problems.push("ball or its label on the frame");
        } else if (!(frame.right <= shape.left && shape.right <= label.left)) {
          problems.push("socket or its label on the frame");
        }
      }
      return problems;
    });
    expect(portProblems).toEqual([]);
    await shot(page, "sample-app", "5-ports");

    // A click on the ball selects the HTTP API inside the component.
    await page.locator("#uml g.port.provided .hit").click();
    await expect(page.locator("#uml-panel h2")).toHaveText("HTTP API (4)");
    await expect(page.locator("#uml g.port.provided.selected")).toHaveCount(1);

    // The beans lie in frames by stereotype, in place of their classes.
    // Where the beans lie depends on the layout, so fly to each of them.
    await loadSearch(page);
    for (const [frame, bean] of [["Services (1)", "OwnerService"], ["Persistence (1)", "OwnerRepository"]]) {
      await flyTo(page, await numberOf(page, bean, "component"));
      await page.click("#uml-out");
      await settle(page);
      await expect(page.locator("#uml text").filter({ hasText: frame }).first()).toBeAttached();
      await expect(page.locator("#uml text").filter({ hasText: bean }).first()).toBeAttached();
    }
    await expectClean(page, "view augmented, zoomed in");
    await shot(page, "sample-app", "6-view-augmented");
    await page.evaluate(() => SDMAP_UML.loadSearch());
    await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
    const bean = await page.evaluate(() => {
      const entries = SDMAP_UML.searchIndex().entries;
      const at = entries.findIndex((e) => e[1] === "component" && e[0] === "OwnerService");
      const classes = entries.filter((e) => e[1] === "unit" && e[0] === "OwnerService").length;
      return { at, classes };
    });
    expect(bean.at).toBeGreaterThanOrEqual(0);
    // The class is there too, found where its bean is.
    expect(bean.classes).toBe(1);
    await page.fill("#uml-search", "OwnerService");
    await page.locator("#uml-results li").filter({ hasText: "component" }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("OwnerService");
    await expect(page.locator("#uml-panel .type").first()).toContainText("component");
    // The details panel draws no diagrams; flows are in the map.
    await expect(page.locator("#uml-panel h3", { hasText: "Sequence" })).toHaveCount(0);
    await expect(page.locator("#uml-panel svg")).toHaveCount(0);
    // A search hit on the class goes to its bean.
    await page.fill("#uml-search", "OwnerService");
    await page.locator("#uml-results li").filter({ hasText: "unit" }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("OwnerService");
    await expect(page.locator("#uml-panel .type").first()).toContainText("component");
    await expectClean(page, "class found at its bean");

    expect(errors).toEqual([]);
  });
  // Zooming into a component: at Fit only its own ports, no line into it;
  // then a port on each part that a delegation reaches, the delegations
  // first as hairlines, then at full strength. Nothing moves meanwhile,
  // and delegations stay apart on screen.
  test("opens a component's ports step by step when zooming in", async ({ page }) => {
    const errors = await open(page, "sample-app");
    await page.click("#uml-fit");
    await settle(page);
    const delegations = page.locator("#uml polyline.edge.delegation");
    const inner = page.locator("#uml g.port.inner");
    await expect(page.locator("#uml g.port").first()).toBeVisible();
    await expect(delegations).toHaveCount(0);
    await expect(inner).toHaveCount(0);

    // World coordinates of each inner port's circle or socket, by port.
    const places = async () => page.evaluate(() => {
      const c = SDMAP_UML.stats().camera, st = document.getElementById("uml-stage").getBoundingClientRect();
      const out = {};
      document.querySelectorAll("#uml g.port.inner").forEach((g, n) => {
        const r = g.querySelector(".ball, .socket").getBoundingClientRect();
        out[g.getAttribute("data-h") + "." + n] = [c.x + (r.left + r.width / 2 - st.left) / c.k, c.y + (r.top + r.height / 2 - st.top) / c.k];
      });
      return out;
    });
    // The smallest distance on screen between two parallel delegation
    // segments that run side by side.
    const closest = async () => page.evaluate(() => {
      const segs = [];
      document.querySelectorAll("#uml polyline.edge.delegation").forEach((pl, n) => {
        const m = pl.getScreenCTM();
        const pts = Array.from(pl.points).map((p) => [m.a * p.x + m.c * p.y + m.e, m.b * p.x + m.d * p.y + m.f]);
        for (let i = 1; i < pts.length; i++) segs.push([n, pts[i - 1], pts[i]]);
      });
      let min = Infinity;
      for (const [n, a, b] of segs) for (const [n2, c, d] of segs) {
        if (n === n2) continue;
        const flat = (p, q) => Math.abs(p[1] - q[1]) < 0.5, up = (p, q) => Math.abs(p[0] - q[0]) < 0.5;
        if (flat(a, b) && flat(c, d) && Math.min(Math.max(a[0], b[0]), Math.max(c[0], d[0])) > Math.max(Math.min(a[0], b[0]), Math.min(c[0], d[0])) && Math.abs(a[1] - c[1]) > 0.5) min = Math.min(min, Math.abs(a[1] - c[1]));
        if (up(a, b) && up(c, d) && Math.min(Math.max(a[1], b[1]), Math.max(c[1], d[1])) > Math.max(Math.min(a[1], b[1]), Math.min(c[1], d[1])) && Math.abs(a[0] - c[0]) > 0.5) min = Math.min(min, Math.abs(a[0] - c[0]));
      }
      return min;
    });

    // Step by step: first hairlines that run on to the parts' borders,
    // with no ports on the parts yet; then full lines, each ending at a
    // port of its part, and the ports stay where they appeared.
    let seen = null, hairlines = false, full = false;
    for (let i = 0; i < 12 && !full; i++) {
      await zoomIn(page, 1.25);
      await expectClean(page, "zooming into the component, step " + i);
      const n = await delegations.count();
      if (n === 0) {
        expect(await inner.count()).toBe(0);
        continue;
      }
      const thin = await page.locator("#uml polyline.edge.delegation.hairline").count();
      if (thin > 0) {
        hairlines = true;
        expect(thin).toBe(n);
        expect(await inner.count()).toBe(0);
        continue;
      }
      full = true;
      expect(await inner.count()).toBeGreaterThan(0);
      const now = await places();
      if (seen) for (const k of Object.keys(now)) if (seen[k]) {
        expect(Math.abs(now[k][0] - seen[k][0])).toBeLessThan(1);
        expect(Math.abs(now[k][1] - seen[k][1])).toBeLessThan(1);
      }
      seen = now;
      // Lines next to each other stay distinguishable from the step they
      // show at full strength.
      if (full) expect(await closest()).toBeGreaterThanOrEqual(4);
    }
    expect(hairlines).toBe(true);
    expect(full).toBe(true);
    await shot(page, "sample-app", "7-component-ports");
    expect(errors).toEqual([]);
  });
});

// The element number of the first element with this name.
// The texts of a selector, from the top down.
function down(page, selector) {
  return page.locator(selector).evaluateAll((ts) =>
    ts.map((t) => [t.textContent, t.getBoundingClientRect().y]).sort((a, b) => a[1] - b[1]).map((t) => t[0]));
}

async function numberOf(page, name, type) {
  await loadSearch(page);
  return page.evaluate(([t, ty]) => {
    const { entries, numbers } = SDMAP_UML.searchIndex();
    return numbers[entries.findIndex((e) => e[0] === t && (!ty || e[1] === ty))] ?? -1;
  }, [name, type]);
}

// Zooms in on the middle of the screen by a factor.
async function zoomIn(page, factor) {
  await page.evaluate((f) => {
    const c = SDMAP_UML.stats().camera, r = document.getElementById("uml-stage").getBoundingClientRect();
    const k = c.k * f;
    SDMAP_UML.zoomTo(c.x + r.width / 2 / c.k - r.width / 2 / k, c.y + r.height / 2 / c.k - r.height / 2 / k, k);
  }, factor);
  await settle(page);
}

// Zooms so that the first node matching the selector fills the screen.
async function zoomToNode(page, selector) {
  const r = await page.locator(selector).first().boundingBox();
  await page.evaluate((r) => {
    const stage = document.getElementById("uml-stage").getBoundingClientRect();
    const c = SDMAP_UML.stats().camera;
    const x = c.x + (r.x - stage.left) / c.k, y = c.y + (r.y - stage.top) / c.k;
    const w = r.width / c.k, h = r.height / c.k;
    const k = Math.min(stage.width / w, stage.height / h) * 0.9;
    SDMAP_UML.zoomTo(x + w / 2 - stage.width / 2 / k, y + h / 2 - stage.height / 2 / k, k);
  }, r);
  await settle(page);
}

const texts = (page, selector) => page.locator(selector).allTextContents();

// What the ref frames of checkout() drew, the page's errors and the state of
// the web map, as the message of a check of their names.
async function refsDrawn(page, errors) {
  const frames = await page.evaluate(() => {
    const g = [...document.querySelectorAll("#uml g.behaviour")]
      .find((b) => [...b.children].some((c) => c.matches("text.behaviour") && c.textContent === "checkout()"));
    if (!g) return "no box";
    return [...g.querySelectorAll("rect.flow-ref")].map((r) => {
      const texts = [];
      for (let e = r.nextElementSibling; e && !(e.tagName === "rect" && e.classList.contains("flow-ref")); e = e.nextElementSibling) {
        if (e.tagName === "text") texts.push([e.getAttribute("class"), e.textContent, e.__text, e.__attrs && e.__attrs["class"], e.__gen]);
      }
      return texts;
    });
  });
  return JSON.stringify({ frames, errors, stats: await page.evaluate(() => SDMAP_UML.stats()) });
}

// Zooms to the first node matching `node`, then further into the middle
// of the screen until `selector` matches (at most `times` doublings).
async function zoomUntil(page, node, selector, times) {
  await zoomToNode(page, node);
  for (let i = 0; i < times && (await page.locator(selector).count()) === 0; i++) await zoomIn(page, 2);
}

test.describe("sample-app behaviours", () => {
  test.skip(!maps.includes("sample-app"), "no sample-app map");

  test("shows the flow of an endpoint in its behaviour box", async ({ page }) => {
    const errors = await open(page, "sample-app");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    // A little closer than the whole bean, for the flow's text.
    await zoomIn(page, 1.3);
    await shot(page, "sample-app", "behaviour-endpoint");
    await expectClean(page, "behaviour of GET /owners/{id}");
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"show(long): String\"))";
    expect(await texts(page, box + " > text.behaviour")).toEqual(["show(long): String"]);
    // Caller, the controller and the service it calls.
    expect(await texts(page, box + " > g.flow > text.flow-head-text")).toEqual(["Caller", "OwnerController", "OwnerService"]);
    // The call is named by its signature: in full where it fits, else cut
    // with the full name as its tooltip.
    const call = await texts(page, box + " > g.flow > text.flow-text");
    expect(call.length).toBe(1);
    expect(call[0]).toContain("show(id: long): String");
    // The call of the service's operation is a ref to its own behaviour,
    // its name broken into lines that fit, in full.
    expect((await texts(page, box + " > g.flow > text.flow-ref-text")).join("")).toBe("OwnerService.welcome(id: long): String");

    // Zoomed in, the ref shows the service's flow inside: its call of the
    // repository, and the name it reads from an Owner.
    await zoomToNode(page, box + " > g.flow > rect.flow-ref");
    await expectClean(page, "zoomed into the ref");
    await shot(page, "sample-app", "behaviour-ref");
    // (Its lines break at spaces, so they are compared without them.)
    expect((await texts(page, box + " g.flow g.flow > text.flow-ref-text")).join("").replace(/ /g, "")).toContain("OwnerRepository.findById(id:long):Optional<Owner>");
    expect(await texts(page, box + " g.flow g.flow > text.flow-state-text")).toContain("◇ Owner.name");

    expect(errors).toEqual([]);
  });

  test("zooms into the data structure of a call in a sequence", async ({ page }) => {
    const errors = await open(page, "sample-app");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"show(long): String\"))";
    await zoomToNode(page, box + " > g.flow > rect.flow-ref");
    // The ref of the service holds the call of the repository: a ref with
    // the class diagram of findById under its name.
    await zoomToNode(page, "g.flow g.flow rect.flow-ref");
    for (let i = 0; i < 6 && (await page.locator("text.struct-name").count()) < 3; i++) {
      await zoomToNode(page, (await page.locator("rect.struct-frame").count()) ? "rect.struct-frame" : "g.flow g.flow rect.flow-ref");
    }
    await shot(page, "sample-app", "sequence-structure");
    await expectClean(page, "data structure of findById");
    expect(await texts(page, "text.struct-title")).toContain("Data structure of findById");
    // The parameters on top, then what the result reaches, each once.
    expect(await texts(page, "text.struct-name")).toEqual(["findById", "Owner", "Owner.Status"]);
    expect(await texts(page, "text.struct-stereotype")).toEqual(["«parameters»", "«record»", "«enumeration»"]);
    expect(await texts(page, "text.struct-label")).toEqual(["result 0..1", "status 1"]);
    // Deep in the flow, it is drawn in screen units, so it stays sharp:
    // its text is about as large on screen as its font.
    const scale = await page.evaluate(() => document.querySelector("text.struct-name").getScreenCTM().a);
    expect(scale).toBeGreaterThan(0.2);
    expect(scale).toBeLessThan(5);
    // A click in it selects the method.
    // (The layer lets pointer events through to the map, which picks.)
    await page.locator("rect.struct-frame").click({ position: { x: 4, y: 4 }, force: true });
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("findById(long)");
    expect(errors).toEqual([]);
  });

  test("shows getters and setters as properties of the bean's state", async ({ page }) => {
    const errors = await open(page, "sample-app");
    expect(await flyTo(page, await numberOf(page, "SampleProperties", "component"))).toBe(true);
    await expectClean(page, "SampleProperties");
    expect(await page.locator("#uml g.box rect.state").count()).toBeGreaterThan(0);
    expect(await texts(page, "#uml g.box > g.text > text.member")).toContain("pageSize: int {get; set}");
    expect(errors).toEqual([]);
  });
});

test.describe("sample-app activities", () => {
  test.skip(!maps.includes("sample-app"), "no sample-app map");

  const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"show(long): String\"))";

  test("says in the title of an activity that the analysis cut it", async ({ page }, info) => {
    // A copy of the map in which every method was cut.
    const copy = info.outputPath("cut");
    fs.cpSync(path.join(mapsDir, "sample-app"), copy, { recursive: true });
    const flows = path.join(copy, "uml", "f");
    for (const name of fs.readdirSync(flows)) {
      const file = path.join(flows, name);
      fs.writeFileSync(file, fs.readFileSync(file, "utf8").replaceAll('"truncated":false', '"truncated":true'));
    }
    await open(page, path.relative(mapsDir, copy));
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, box);
    expect(await texts(page, box + " > g.activity > text.act-title")).toEqual(["act show(long) (incomplete)"]);
  });

  test("shows the activity of an endpoint, selects its action, jumps from it and back", async ({ page }) => {
    const errors = await open(page, "sample-app");
    expect(await page.locator("#uml-flow-mode").inputValue()).toBe("activity");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await shot(page, "sample-app", "activity-endpoint");
    await expectClean(page, "activity of GET /owners/{id}");
    // The method that serves the entry, its parameter and result on the
    // frame, and its call of the service's behaviour, with the rake.
    expect(await texts(page, box + " > g.activity > text.act-title")).toEqual(["act show(long)"]);
    expect(await texts(page, box + " > g.activity > text.act-text")).toEqual(["OwnerService.welcome(long)", "long", "String"]);
    expect(await page.locator(box + " > g.activity > rect.act-param").count()).toBe(2);
    expect(await page.locator(box + " > g.activity > path.act-rake").count()).toBe(1);
    // The service field it reads to call the service is no data flow.
    expect(await page.locator(box + " > g.activity > rect.act-object").count()).toBe(0);

    // A click on the action selects the method it calls and marks the
    // action, without moving.
    const before = await page.evaluate(() => SDMAP_UML.stats().camera);
    const action = page.locator(box + " > g.activity > rect.act-node.kind-action");
    await action.click({ position: { x: 30, y: 6 } });
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("welcome(long)");
    await expect(page.locator(box + " > g.activity > rect.act-node.kind-action.selected")).toHaveCount(1);
    expect(await page.evaluate(() => SDMAP_UML.stats().camera)).toEqual(before);
    const link = page.url();

    // A double click flies to the service's behaviour, Back returns.
    await action.dblclick({ position: { x: 30, y: 6 } });
    await settle(page);
    expect(page.url()).toContain("element=function:");
    expect(decodeURIComponent(page.url())).toContain("OwnerService#welcome");
    const welcome = "#uml g.behaviour:has(> text.behaviour.selected)";
    expect((await texts(page, welcome + " > text.behaviour"))[0]).toMatch(/^welcome\(long\)/);
    await page.goBack();
    await settle(page);
    const after = await page.evaluate(() => SDMAP_UML.stats().camera);
    expect(after.k).toBeCloseTo(before.k, 6);
    expect(after.x).toBeCloseTo(before.x, 3);
    expect(after.y).toBeCloseTo(before.y, 3);
    expect(page.url()).toBe(link);
    expect(errors).toEqual([]);
  });

  test("selects a parameter and a result as the value at that place", async ({ page }) => {
    const errors = await open(page, "sample-app");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"show(long): String\"))";
    await zoomToNode(page, box);
    const show = "#uml g.activity:has(> text.act-title:text-is(\"act show(long)\"))";
    const pin = (type) => page.locator(show + " > text.act-text").filter({ hasText: new RegExp("^" + type + "$") }).first();

    // The parameter: named, of show(), from the path variable of the same
    // name; long is built in, so its uses are not listed.
    await pin("long").click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("id");
    expect(await texts(page, "#uml-panel h2 + .type")).toEqual(["parameter · long"]);
    expect(await texts(page, "#uml-panel h3")).toEqual(["Belongs to", "Comes from (1)"]);
    expect(await texts(page, "#uml-panel h3.pin-flow + ul li")).toEqual(["GET /owners/{id} path variable {id} by name"]);
    expect(await texts(page, "#uml-panel .pin-type")).toEqual(["long is a built-in type: its uses across the project are not listed."]);
    await expect(page.locator(show + " > rect.act-param.selected")).toHaveCount(1);
    await shot(page, "sample-app", "pin-parameter");

    // The result goes back as the response.
    await pin("String").click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("result");
    expect(await texts(page, "#uml-panel h3.pin-flow")).toEqual(["Goes to (1)"]);
    expect(await texts(page, "#uml-panel h3.pin-flow + ul li")).toEqual(["GET /owners/{id} response body"]);

    // A result of a class of the map: findById() gives an Optional<Owner>,
    // the class Owner, with the structures it is used in.
    expect(await flyTo(page, await numberOf(page, "findById(long)"))).toBe(true);
    const find = "#uml g.activity:has(> text.act-title:text-is(\"act findById(long)\"))";
    for (let i = 0; i < 4 && (await page.locator(find + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await page.locator(find + " > text.act-text").filter({ hasText: /^Optional$/ }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("result");
    expect(await texts(page, "#uml-panel h3")).toEqual(["Belongs to", "Type", "Used in (7)"]);
    // Only signatures whose data structure has an Owner, as that of a bean that
    // holds some, not every use of the class.
    expect(await texts(page, "#uml-panel h3.flow-used + ul li")).toEqual([
      "OwnerApi(service: OwnerService)", "findAll(): List<Owner>", "list(): List<Owner>", "all(): List<Owner>",
      "OwnerService(repository: OwnerRepository)", "findById(id: long): Optional<Owner>", "OwnerController(service: OwnerService)"
    ]);
    expect(await texts(page, "#uml-panel h3 + p a")).toContain("Owner");
    await expect(page.locator("#uml-panel .pin-type")).toHaveCount(0);
    expect(errors).toEqual([]);
  });

  test("jumps to a method at the highest abstraction that shows it", async ({ page }) => {
    const errors = await open(page, "sample-app");
    await loadSearch(page);
    // show(long) serves GET /owners/{id} and is a behaviour of the bean
    // OwnerController: a jump lands on the bean's box with its activity,
    // not on the class one level further down.
    const bean = await page.evaluate((n) => SDMAP_UML.place(n)[0], await numberOf(page, "OwnerController", "component"));
    const show = await numberOf(page, "show(long)");
    expect(await page.evaluate((n) => SDMAP_UML.place(n), show)).toEqual([bean, show]);
    expect(await flyTo(page, show)).toBe(true);
    await expect(page.locator("#uml g.activity:has(> text.act-title:text-is(\"act show(long)\"))")).toHaveCount(1);
    await expect(page.locator("#uml-panel h2")).toHaveText("show(long)");
    expect(errors).toEqual([]);
  });

  test("switches one box or all boxes to the sequence, kept in the link", async ({ page }) => {
    const errors = await open(page, "sample-app");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, box);
    expect(await page.locator(box + " > g.activity").count()).toBe(1);
    // The dot of the box shows its sequence, and only its.
    await page.locator(box + " > circle.flow-switch").click();
    await settle(page);
    expect(await page.locator(box + " > g.flow").count()).toBe(1);
    expect(await page.locator(box + " > g.activity").count()).toBe(0);
    expect(page.url()).toMatch(/switched=[0-9a-f]+:[0-9]+/);
    const link = page.url();
    await page.locator(box + " > circle.flow-switch").click();
    await settle(page);
    expect(await page.locator(box + " > g.activity").count()).toBe(1);
    expect(page.url()).not.toContain("switched=");

    // The toolbar switches all of them.
    await page.selectOption("#uml-flow-mode", "sequence");
    await settle(page);
    expect(page.url()).toContain("behaviours=sequence");
    expect(await page.locator("#uml g.behaviour > g.activity").count()).toBe(0);
    expect(await page.locator(box + " > g.flow").count()).toBe(1);

    // A link restores the single switch.
    await page.goto(link);
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await settle(page);
    expect(await page.locator("#uml-flow-mode").inputValue()).toBe("activity");
    expect(page.url()).toMatch(/switched=[0-9a-f]+:[0-9]+/);
    expect(errors).toEqual([]);
  });
});

test.describe("behaviours", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  test("lays many behaviours out in a column and a long flow in sections", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "ClinicService", "component"))).toBe(true);
    await shot(page, "behaviours", "column");
    await expectClean(page, "column");
    // The bean's box, selected by the flight, by its key: it is long, and
    // its header is off screen.
    const key = await page.evaluate(() => SDMAP_UML.selection().h);
    const clinic = "#uml g.box[data-h=\"" + key + "\"]";
    // The flight shows the whole long bean, with its name readable. Its
    // behaviours open with its ports, at the bean level: farther out they
    // are hidden, a closer look shows them. The flight's own zoom sits near
    // that level, where browsers' text sizes differ, so look from either
    // side of it.
    await zoomIn(page, 1 / 2);
    expect(await page.locator(clinic + " g.behaviours").count()).toBe(0);
    await zoomIn(page, 5);
    expect(await texts(page, clinic + " text.behaviours")).toEqual(["Behaviour (23)"]);
    // The methods one below the other. A name too long for one
    // line goes on in more (here after the comma), in full: no box cuts it
    // with "…". The column is long, so the camera goes down it from the
    // first and collects the names it reads.
    expect(await flyTo(page, await numberOf(page, "operation02()"))).toBe(true);
    await zoomIn(page, 1 / 2);
    const at = {};
    for (let i = 0; i < 40 && Object.keys(at).length < 23; i++) {
      const seen = await page.locator(clinic + " g.behaviour").evaluateAll((gs) => {
        const c = SDMAP_UML.stats().camera;
        return gs.map((g) => [Array.from(g.querySelectorAll(":scope > text.behaviour")).map((t) => t.textContent).join(" "),
          c.y + g.getBoundingClientRect().top / c.k]);
      });
      for (const [n, y] of seen) if (n) at[n] = y;
      await page.evaluate(() => {
        const c = SDMAP_UML.stats().camera, r = document.getElementById("uml-stage").getBoundingClientRect();
        SDMAP_UML.zoomTo(c.x, c.y + r.height / 2 / c.k, c.k);
      });
      await settle(page);
    }
    // From the top down.
    const names = Object.keys(at).sort((a, b) => at[a] - at[b]);
    expect(names.length).toBe(23);
    // First those that use a contract, grouped by it (operation02() sends
    // audit, importOwners() reads owners), then the others by name.
    expect(names.slice(0, 2)).toEqual(["operation02()", "importOwners(List, boolean): int"]);
    expect(names.filter((n) => n.includes("…"))).toEqual([]);
    expect(names.slice(2)).toEqual(names.slice(2).sort());

    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "importOwners()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.flow";
    // 70 calls in sections of 22 steps.
    for (let i = 0; i < 3 && (await page.locator(box + " > text.flow-section").count()) === 0; i++) await zoomIn(page, 2);
    await shot(page, "behaviours", "long-flow");
    await expectClean(page, "long flow");
    expect(await texts(page, box + " > text.flow-section")).toEqual(["Section 1/3", "Section 2/3", "Section 3/3"]);
    // Lifelines are the beans, repeated for each section; a class that is
    // no bean (Owner) has none.
    const heads = await texts(page, box + " > text.flow-head-text");
    expect(heads.slice(0, 6)).toEqual(["Caller", "ClinicService", "PetRepository", "OwnerRepository", "ClinicSettings", "Caller"]);
    expect(heads).not.toContain("Owner");
    const marks = await texts(page, box + " > text.flow-state-text");
    expect(marks).toContain("◆ defaultCity");
    expect(marks).toContain("◇ pageSize");
    expect(marks).toContain("◇ Owner.city");
    // Calls of its own operations are refs without the bean's name; the
    // private helper check() is followed into, so its call of the pet
    // repository is in the flow, and check() itself is not.
    const refs = await texts(page, box + " > text.flow-ref-text");
    expect(refs).toContain("operation05()");
    expect(refs).toContain("PetRepository.save1()");
    expect(refs.join(" ")).not.toContain("check()");
    expect(errors).toEqual([]);
  });
});

test.describe("behaviours regions", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  // importAll() of ImportController is started by POST /import, reads the
  // table owners deeper in its flow and sends audit deeper in.
  test("shows what starts a bean's behaviours left of it, everything else they use right of it", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await shot(page, "behaviours", "regions");
    await expectClean(page, "regions");
    const regions = "#uml g.box[data-h=\"" + (await page.evaluate(() => SDMAP_UML.selection().h)) + "\"] > g.regions";
    expect(await texts(page, regions + " > text.region-title")).toEqual(["Triggers", "Uses & effects"]);
    expect(await texts(page, regions + " text.contract-name")).toEqual(["POST /import", "audit", "owners", "visits"]);
    // Each contract by its shape and category; one deeper in the flow is
    // dotted and says so.
    await expect(page.locator(regions + " > g.contract.shape-call.cat-control")).toHaveCount(1);
    // The owners and the visits that its queries join: the bean uses both.
    await expect(page.locator(regions + " > g.contract.shape-table.cat-data.deep")).toHaveCount(2);
    await expect(page.locator(regions + " > g.contract.shape-channel.cat-control.deep")).toHaveCount(1);
    expect(await texts(page, regions + " text.contract-tech")).toContain("sql · deeper");
    // A solid line from what starts the behaviour to a port of it; from
    // another port a line that joins the one into the frame of what it uses,
    // which is dotted, as all of that lies deeper in, and grey, as its
    // categories differ.
    await expect(page.locator(regions + " > line.region-link.start")).toHaveCount(1);
    await expect(page.locator(regions + " > line.region-link.stub")).toHaveCount(1);
    await expect(page.locator(regions + " > circle.region-join")).toHaveCount(1);
    await expect(page.locator(regions + " > line.region-link.group.deep.cat-mixed[marker-end]")).toHaveCount(1);
    await expect(page.locator(regions + " > line.region-link")).toHaveCount(1 + 1 + 2);
    // The lines start and end beside the bean's frame, not inside a region.
    const frame = await page.locator("#uml g.box[data-h] > rect.frame.selected").boundingBox();
    for (const l of await page.locator(regions + " > line.region-link").evaluateAll((ls) => ls.map((l) => l.getBoundingClientRect()))) {
      expect(l.right).toBeGreaterThan(frame.x);
      expect(l.left).toBeLessThan(frame.x + frame.width);
    }
    // A click on a contract selects its element; a double click goes there.
    await page.locator(regions + " > g.contract.shape-table").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("owners");
    expect(errors).toEqual([]);
  });
});

test.describe("contracts", () => {
  test.skip(!maps.includes("contracts"), "no contracts map");

  // EventHub.onEvent() listens on 24 topics, replay() on one of them.
  test("shows a bean's contracts and its behaviours at the same zoom, many triggers on one bus", async ({ page }) => {
    const errors = await open(page, "contracts");
    expect(await flyTo(page, await numberOf(page, "EventHub", "component"))).toBe(true);
    const bean = "#uml g.box[data-h=\"" + (await page.evaluate(() => SDMAP_UML.selection().h)) + "\"]";
    await page.keyboard.press("Escape");
    // From far out to close: the contracts never show without the
    // behaviours they lead to.
    await zoomIn(page, 0.25);
    let seen = false;
    for (let i = 0; i < 8; i++) {
      const regions = await page.locator(bean + " > g.regions").count();
      const behaviours = await page.locator(bean + " > g.behaviours").count();
      expect(behaviours > 0, "behaviours with the contracts, step " + i).toBe(regions > 0);
      if (regions > 0) seen = true;
      await zoomIn(page, 1.4);
    }
    expect(seen).toBe(true);

    expect(await flyTo(page, await numberOf(page, "EventHub", "component"))).toBe(true);
    await page.keyboard.press("Escape");
    await settle(page);
    await shot(page, "contracts", "bus");
    await expectClean(page, "a bean with many triggers");
    const regions = bean + " > g.regions";
    await expect(page.locator(regions + " g.contract.shape-channel")).toHaveCount(24 + 2);
    // onEvent() takes its 24 topics in through one port, on a bus with
    // their number; replay() has a port of its own for its one topic.
    // Right, one port each for all that they use: "orders" has a frame of
    // both, the rest one of each.
    await expect(page.locator(regions + " > line.region-link.bus:not(.stub)")).toHaveCount(2);
    await expect(page.locator(regions + " > line.region-link.stub")).toHaveCount(2);
    expect(await texts(page, regions + " > text.region-title.group")).toEqual(["Used by both", "Used by onEvent", "Used by replay"]);
    await expect(page.locator(regions + " > circle.region-join")).toHaveCount(2 + 1 + 1);
    expect(await texts(page, regions + " > text.bus-count")).toEqual(["24"]);
    await expect(page.locator(regions + " > circle.region-port")).toHaveCount(1 + 1 + 2);
    expect(errors).toEqual([]);
  });

  test("shows the tables of the database in its card, with a line from each port's name to its card", async ({ page }) => {
    const errors = await open(page, "contracts");
    await zoomToNode(page, "#uml g.box.kind-component");
    for (let i = 0; i < 8 && (await page.locator("#uml g.box.card.kind-package g.box.kind-table").count()) === 0; i++) await zoomIn(page, 1.4);
    const card = "#uml g.box.card.kind-package";
    await zoomToNode(page, card);
    await zoomIn(page, 0.5);
    await shot(page, "contracts", "cards");
    await expectClean(page, "the cards of the interfaces");
    // A class diagram of the tables, readable with the card.
    expect((await texts(page, card + " g.box.kind-table > g.text > text")).join(" ")).toContain("id: BIGINT {PK}");
    expect(await texts(page, card + " g.box.kind-table > g.text > text.name")).toEqual(expect.arrayContaining(["orders", "order_lines"]));
    // A dotted line from the name of each port that has a card to it: the
    // HTTP API, the Kafka topics as Consumed and Emitted events, the
    // Database and the Configuration.
    await expect(page.locator("#uml g.port:not(.secondary) path.card-link")).toHaveCount(5);
    expect(errors).toEqual([]);
  });
});

test.describe("behaviours dispatch", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"importAll()\"))";

  // importAll() calls Notifier.notify(), which MailNotifier and
  // LogNotifier implement, and a lambda of ImportController, and
  // Auditor.audit(), which nothing in the map implements. In the sequence
  // both are extension points: each call is an alt frame named after the
  // called method, one alternative per implementation, as in the
  // activity; the lambda's is a row named by its line.
  test("shows a call of an extension point as alternatives in the sequence", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await shot(page, "behaviours", "dispatch-sequence");
    await expectClean(page, "sequence of POST /import");
    const flow = box + " > g.flow";
    expect(await texts(page, flow + " > text.flow-alt-text")).toEqual(["alt Notifier.notify()", "alt Auditor.audit()"]);
    expect(await texts(page, flow + " > text.flow-alt-guard")).toEqual(["[λ:60]", "[LogNotifier]", "[MailNotifier]", "no implementation in the map"]);
    // Each alt is a frame of a row that names the called method and a row
    // per alternative, with a dashed line between two alternatives.
    expect(await page.locator(flow + " > path.flow-alt").count()).toBe(5);
    expect(await page.locator(flow + " > line.flow-alt-sep").count()).toBe(2);
    // Each implementation is a ref to its own method on its bean.
    const refs = await texts(page, flow + " > text.flow-ref-text");
    expect(refs).toContain("MailNotifier.notify()");
    expect(refs).toContain("LogNotifier.notify()");
    expect(refs.join(" ")).not.toContain("audit()");

    // A click on an alternative selects the implementation.
    await page.locator(flow + " > text.flow-ref-text", { hasText: "LogNotifier.notify()" }).click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("notify()");
    expect(decodeURIComponent(page.url())).toContain("LogNotifier#notify");
    expect(errors).toEqual([]);
  });

  test("shows a call of an extension point as a decision in the activity", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    await shot(page, "behaviours", "dispatch-activity");
    await expectClean(page, "activity of POST /import");
    const words = await texts(page, box + " > g.activity > text");
    expect(words).toContain("Notifier.notify()");
    expect(words).toContain("[MailNotifier]");
    expect(words).toContain("[LogNotifier]");
    // A lambda that implements Notifier.notify() is a branch too, named by
    // its class and line, and opens like any lambda.
    expect(words).toContain("[ImportController λ:60]");
    await expect(page.locator(box + " > g.activity > rect.act-node.kind-lambda")).toHaveCount(1);
    // Auditor.audit(), which nothing in the map implements, is no decision
    // but a call like any other, here in a step where the map ends.
    expect(words.join(" ")).toContain("Auditor.audit()");
    expect(words.join(" ")).not.toContain("no implementation");
    expect(words.filter((w) => w === "Auditor.audit()")).toEqual([]);
    expect(errors).toEqual([]);
  });

  test("a step with many calls names eight of them, and the panel all", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await page.evaluate(() => {
      const flows = SDMAP_UML.flows, many = (n, c) => Array.from({ length: n }, (_, i) => c + (i + 1) + "()");
      const change = (x, lists) => {
        if (!x || typeof x !== "object") return;
        if (x[0] === "internal") {
          const extra = Array.isArray(x[6]) ? x[6] : lists[x[6].s];
          extra[0] = many(40, "call");
          extra[1] = many(9, "bean");
        }
        Object.values(x).forEach((y) => change(y, lists));
      };
      SDMAP_UML.flows = function (...args) { change(args, args[3]); return flows.apply(this, args); };
    });
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    const words = (await texts(page, box + " > g.activity > text")).join(" ");
    expect(words).toContain("call8(), + 32 more");
    expect(words).toContain("bean8(), + 1 more");
    expect(words).not.toContain("call9()");
    const r = await page.locator(box + " > g.activity > rect.act-node.kind-internal").first().boundingBox();
    await page.mouse.click(r.x + r.width / 2, r.y + r.height / 2);
    await settle(page);
    const lists = page.locator("#uml-panel section.list");
    await expect(lists.nth(0).locator("h3")).toHaveText("This step calls (40)");
    await expect(lists.nth(0).locator("li")).toHaveCount(40);
    await expect(lists.nth(1).locator("h3")).toHaveText("This step reaches (9)");
    expect(errors).toEqual([]);
  });

  test("a text with lines at a step stands in lines, one below the other", async ({ page }) => {
    const errors = await open(page, "behaviours");
    const lines = ["also: Transactions", "also possible on persist:", ...Array.from({ length: 14 }, (_, i) => "\u00B7 Listener" + i + ".created")];
    await page.evaluate((text) => {
      const flows = SDMAP_UML.flows;
      SDMAP_UML.flows = function (...args) {
        Object.values(args[1]).forEach((a) => a.nodes.forEach((n) => { if (n[0] === "action" && n.length === 7) n.push(text); }));
        return flows.apply(this, args);
      };
    }, lines.join("\n"));
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    const drawn = await page.locator(box + " > g.activity > text.act-also").evaluateAll((ts) =>
      ts.map((t) => ({ text: t.textContent, x: t.getAttribute("x"), y: +t.getAttribute("y") })));
    const first = drawn.slice(0, lines.length);
    expect(first.map((l) => l.text)).toEqual(lines);
    expect(new Set(first.map((l) => l.x)).size).toBe(1);
    first.slice(1).forEach((l, i) => expect(l.y).toBeGreaterThan(first[i].y));
    await expectClean(page, "activity with a text in lines");
    expect(errors).toEqual([]);
  });

  test("marks where the map ends in the activity and says why", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    await shot(page, "behaviours", "dead-end-activity");
    await expectClean(page, "activity of POST /import");
    const words = await texts(page, box + " > g.activity > text.act-ends");
    expect(words.sort()).toEqual(["⊣ 1 call ends the map", "⊣ 2 calls end the map"]);
    // The call where the map ends is hatched; libraries and the JDK are
    // not, nor is the step whose other call opens validate().
    const ends = page.locator(box + " > g.activity > rect.act-node.ends");
    await expect(ends).toHaveCount(1);
    expect(await ends.evaluate((r) => getComputedStyle(r).fill)).toContain("p-ends");
    // A click names the call and why the map ends there.
    const r = await ends.boundingBox();
    await page.mouse.click(r.x + r.width / 2, r.y + r.height / 2);
    await settle(page);
    await expect(page.locator("#uml-panel h3.ends")).toHaveText("⊣ End of the map");
    await expect(page.locator("#uml-panel p.ends-detail")).toHaveCount(2);
    await expect(page.locator("#uml-panel p.ends-detail").first()).toContainText("Auditor.audit(): The called method has no code in the map");
    await expect(page.locator("#uml-panel p.ends-detail").last()).toContainText("Listener.accept()");
    await shot(page, "behaviours", "dead-end-panel");
    expect(errors).toEqual([]);
  });

  // Hatched means that nothing opens further in: a step where the map
  // ends at all of its calls stays closed, a step with a call that opens
  // is drawn as usual and shows its calls one below the other, the one
  // where the map ends hatched.
  test("hatches only steps that open nothing and stacks the calls of a step", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    const mixed = box + " > g.activity > .act-node:not(.ends)";
    const steps = "#uml-deep g.act-steps";
    await zoomUntil(page, mixed, steps + " > rect.kind-step.ends", 8);
    await shot(page, "behaviours", "mixed-step-open");
    await expectClean(page, "the step with validate() opened");
    expect(await texts(page, steps + " text.act-text")).toEqual(["validate()", "Listener.accept()", "⊣ not in the map"]);
    const calls = await page.locator(steps + " > rect.kind-step").evaluateAll((rs) => rs.map((r) => r.getBoundingClientRect()));
    expect(calls.length).toBe(2);
    expect(calls[0].left).toBeCloseTo(calls[1].left, 0);
    expect(calls[0].width).toBeCloseTo(calls[1].width, 0);
    expect(calls[0].bottom < calls[1].top).toBe(true);
    await expect(page.locator(steps + " > rect.kind-step.helper")).toHaveCount(1);
    await expect(page.locator(steps + " > rect.kind-step.ends")).toHaveCount(1);

    // The step where the map ends at its only call stays closed, however
    // far one zooms in.
    await flyTo(page, await numberOf(page, "ImportController", "component"));
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.activity > rect.act-frame");
    await zoomToNode(page, box + " > g.activity > rect.act-node.ends");
    for (let i = 0; i < 4; i++) await zoomIn(page, 2);
    await shot(page, "behaviours", "dead-end-closed");
    await expect(page.locator(steps)).toHaveCount(0);
    await expect(page.locator(box + " > g.activity > rect.act-node.ends")).toHaveCount(1);
    expect(errors).toEqual([]);
  });
});

test.describe("behaviours activities", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  const golden = path.join(__dirname, "golden", "activity-layouts.json");

  // Nodes, object nodes and the parameters on the frame, as rects.
  const rects = (lay) => lay.nodes.map((n) => [n.x - n.w / 2, n.y - n.h / 2, n.w, n.h])
    .concat(lay.objects.map((o) => [o.x, o.y, o.w, o.h]))
    .concat(lay.borders.map((o) => [o.x, o.y, o.w, o.h]));
  const overlap = (a, b) => a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3];

  test("draws branches, a loop, a protected region and data flow, laid out the same every time", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "importOwners()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    await shot(page, "behaviours", "activity");
    await expectClean(page, "activity of importOwners()");
    const words = await texts(page, box + " > text");
    // Internal steps name their calls and what the helper reaches; calls
    // of beans and of own behaviours are actions; a getter and a setter
    // are data flow, so is the field written after the create.
    expect(words).toContain("internal: check()");
    expect(words).toContain("reaches OwnerRepository,");
    expect(words).toContain("internal: List.add()");
    expect(words).toContain("OwnerRepository.query1()");
    expect(words).toContain("operation05()");
    expect(words).toContain("new Owner");
    expect(words).toContain("pageSize : String");
    expect(words).toContain("defaultCity : String");
    expect(words).toContain("name : String");
    expect(words).toContain("[true]");
    expect(words).toContain("[false]");
    expect(words).toContain("IllegalStateException");
    expect(words).toContain("computed (line 18)");
    expect(words).toContain("List");
    expect(words).toContain("int");
    // One outline round the three protected nodes.
    expect(await page.locator(box + " > rect.act-region").count()).toBe(1);
    expect(await page.locator(box + " > polyline.act-exception").count()).toBe(1);

    // The layouts of both activities of the bean: nothing overlaps, and
    // they are the same in every browser and every run. The controller's
    // file loads only once its behaviour is drawn, so go there first.
    expect(await flyTo(page, await numberOf(page, "ImportController", "component"))).toBe(true);
    await zoomToNode(page, "#uml g.behaviour:has(> text.behaviour:text-is(\"importAll()\"))");
    // Only the files of the two beans count: others nearby may load too.
    const beans = ["ClinicService", "ImportController"];
    const keys = await page.evaluate((names) => {
      const { entries: e, numbers } = SDMAP_UML.searchIndex();
      return names.map((n) => SDMAP_UML.place(numbers[e.findIndex((x) => x[0] === n && x[1] === "component")])[0].slice(-1)[0]);
    }, beans);
    await page.waitForFunction((ks) => ks.every((k) => SDMAP_UML.activityFiles()[k]), keys);
    const layouts = await page.evaluate((ks) => {
      const out = {};
      const files = SDMAP_UML.activityFiles();
      ks.slice().sort().forEach((f) => files[f].forEach((m) => { out[f + ":" + m] = SDMAP_UML.activityLayout(f, m); }));
      return out;
    }, keys);
    // importOwners(), operation01(), operation02(), the helper check() and
    // its lambda, importAll() of the controller, its helper validate() and
    // the lambda in it that implements Notifier.notify().
    expect(Object.keys(layouts).length).toBe(8);
    for (const [key, lay] of Object.entries(layouts)) {
      const all = rects(lay);
      for (let i = 0; i < all.length; i++) {
        for (let j = i + 1; j < all.length; j++) expect(overlap(all[i], all[j]), key + ": " + i + " and " + j).toBe(false);
      }
      for (const r of all) {
        expect(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= lay.w + 1e-6 && r[1] + r[3] <= lay.h + 1e-6, key + " inside").toBe(true);
      }
      // A handler is below the nodes it protects: the exception's edge
      // leaves the region downwards and ends below it.
      for (const r of lay.regions) {
        const bottom = Math.max(...r.boxes.map((b) => b[1] + b[3]));
        expect(r.pts[0][1], key + " exception leaves the region").toBeCloseTo(bottom, 6);
        expect(r.pts[r.pts.length - 1][1] > bottom, key + " handler below").toBe(true);
      }
    }
    if (process.env.SDMAP_UPDATE_GOLDEN) {
      fs.mkdirSync(path.dirname(golden), { recursive: true });
      fs.writeFileSync(golden, JSON.stringify(layouts, null, 1) + "\n");
    }
    expect(layouts).toEqual(JSON.parse(fs.readFileSync(golden, "utf8")));
    expect(errors).toEqual([]);
  });
});

test.describe("pipelines", () => {
  test.skip(!maps.includes("pipelines"), "no pipelines map");

  // The words of the pipeline in the method's activity, zoomed in until
  // its filters are readable.
  async function pipelineWords(page, method, nth) {
    expect(await flyTo(page, await numberOf(page, method, "function"))).toBe(true);
    const tube = page.locator("rect.act-node.kind-pipeline");
    for (let i = 0; i < 6 && (await tube.count()) <= nth; i++) await zoomIn(page, 2);
    await zoomToNode(page, "rect.act-node.kind-pipeline >> nth=" + nth);
    return texts(page, "text");
  }

  test("draws a Flux as a tube of filters with object flow, constants and what a step receives", async ({ page }) => {
    const errors = await open(page, "pipelines");
    const words = await pipelineWords(page, "importAll(Flux)", 0);
    await shot(page, "pipelines", "flux");
    await expectClean(page, "pipeline of importAll()");
    expect(words).toContain("↻ for each String, as it arrives");
    expect(words).toContain("String [*]");
    expect(words).toContain("call and wait, up to 4 at once");
    expect(words).toContain("CatalogClient.fetch()");
    expect(words).toContain("receive Item");
    expect(words).toContain("keep if");
    expect(words).toContain("isActive()");
    expect(words).toContain("group into batches of 100");
    expect(words).toContain("List<Item> [*]");
    expect(words).toContain("call and wait, one after another");
    expect(words).toContain("receive Item [*]");
    expect(words).toContain("when all are done");
    expect(words).toContain("no result");
    // Each step feeds the next by object flow, through its object node.
    expect(await page.locator("line.act-data").count()).toBeGreaterThanOrEqual(10);
    expect(await page.locator("path.act-node.kind-accept").count()).toBe(2);
    expect(errors).toEqual([]);
  });

  test("draws a Mono with its failing steps and the exception it handles", async ({ page }) => {
    const errors = await open(page, "pipelines");
    const words = await pipelineWords(page, "pricedOrder(long)", 1);
    await shot(page, "pipelines", "mono");
    await expectClean(page, "pipeline of pricedOrder()");
    expect(words).toContain("one Order or none, later");
    expect(words).toContain("if none, fail with");
    expect(words).toContain("OrderNotFound");
    expect(words).toContain("Order [1]");
    expect(words).toContain("call and wait");
    expect(words).toContain("receive Price");
    expect(words).toContain("transform with");
    expect(words).toContain("toDto()");
    expect(words).toContain("on TimeoutException, instead");
    expect(await page.locator("rect.pipe-filter.err").count()).toBe(2);
    expect(errors).toEqual([]);
  });

  test("shows a lambda handed to a call as a chip on that call, whose body opens there", async ({ page }) => {
    const errors = await open(page, "pipelines");
    expect(await flyTo(page, await numberOf(page, "confirm(Order)", "function"))).toBe(true);
    const step = ".act-node";
    for (let i = 0; i < 6 && (await page.locator(step).count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, step);
    await shot(page, "pipelines", "callbacks");
    await expectClean(page, "activity of confirm()");
    const words = await texts(page, "text");
    expect(words.some((w) => /^TransactionTemplate\.execute\(λ:\d+\)$/.test(w))).toBe(true);
    expect(words.some((w) => /^ExecutorService\.submit\(λ:\d+\)$/.test(w))).toBe(true);
    // No lambda node of its own any more; the chip is a span of its own.
    expect(await page.locator("rect.act-node.kind-lambda").count()).toBe(0);
    expect(await page.locator("tspan.act-lam").count()).toBeGreaterThanOrEqual(2);
    // Zoomed in on a step, it opens the lambda's body.
    await zoomIn(page, 2.5);
    await shot(page, "pipelines", "callback-body");
    await expectClean(page, "opened lambda of confirm()");
    expect(await page.locator("g.act-inner").count()).toBeGreaterThanOrEqual(2);
    expect(errors).toEqual([]);
  });
});

test.describe("creations", () => {
  test.skip(!maps.includes("creations"), "no creations map");

  const box = "#uml g.behaviour:has(> text.selected) > g.activity";

  test("creates an object in a block, a step per attribute, each call opening as anywhere", async ({ page }) => {
    const errors = await open(page, "creations");
    expect(await flyTo(page, await numberOf(page, "summarize(Order)", "function"))).toBe(true);
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-node.kind-creation");
    await shot(page, "creations", "block");
    await expectClean(page, "creation block of summarize()");
    // One block instead of the builder's calls, entered and left by a
    // port; the object it creates is its output.
    expect(await page.locator(box + " > rect.act-node.kind-creation").count()).toBe(1);
    expect(await page.locator(box + " > rect.act-port").count()).toBe(2);
    const words = await texts(page, box + " > text");
    expect(words).toContain("✎ Create Summary");
    for (const w of ["id ←", "name ←"]) expect(words).toContain(w);
    expect(words).toContain("amount ← total(Order)");
    expect(words).toContain("discount ← computed");
    expect(words).toContain("status ← isPaid() ? … : …");
    expect(words.some((w) => w.startsWith("internal:"))).toBe(false);
    // Getters, the other bean's call and the helper are steps of their
    // own, with the rake; the helper's result flows into both steps it
    // feeds.
    for (const w of ["Order.getId()", "Order.getCustomerId()", "CustomerClient.name(String)", "total(Order)", "Order.isPaid()"]) {
      expect(words).toContain(w);
    }
    expect(await page.locator(box + " > path.act-rake").count()).toBe(5);
    expect(await page.locator(box + " > polyline.creation-flow").count()).toBe(2);

    // Zoomed in on a getter, it opens its activity as any call does: its
    // label becomes the tag.
    await zoomUntil(page, box + " > rect.act-node.kind-action >> nth=0", "#uml-deep g.activity", 10);
    await shot(page, "creations", "getter-open");
    expect(await page.locator("text.act-tag", { hasText: "Order.getId()" }).count()).toBe(1);
    expect(await page.locator("#uml-deep g.activity > text.act-title").count()).toBeGreaterThan(0);
    expect(errors).toEqual([]);
  });
});

test.describe("branches", () => {
  test.skip(!maps.includes("branches"), "no branches map");

  test("shows when the steps of a sequence run in frames, a helper in each branch", async ({ page }) => {
    const errors = await open(page, "branches");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "OrderService", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"place()\"))", flow = box + " > g.flow";
    await zoomToNode(page, box);
    await shot(page, "branches", "sequence");
    await expectClean(page, "sequence of place()");
    expect(await texts(page, flow + " > text.flow-alt-text")).toEqual([
      "alt [if order.isNew()]", "loop [while mails.hasNext()]", "alt [if order.failed()]", "critical [until an exception]"]);
    expect(await texts(page, flow + " > text.flow-alt-guard")).toEqual([
      "[if not (order.isNew())]", "[if not (order.failed())]", "[if com.shop.MailException is thrown]"]);
    expect(await texts(page, flow + " > text.flow-ref-text")).toEqual([
      "Stock.count()", "Orders.save()", "Stock.count()", "Orders.update()", "Mails.send()",
      "Orders.undo()", "Mails.invoice()", "Mails.log()", "Orders.close()"]);
    expect(errors).toEqual([]);
  });
});

test.describe("parallel", () => {
  test.skip(!maps.includes("parallel"), "no parallel map");

  // offer() starts price() and count(), calls next() meanwhile, waits for
  // both and calls save().
  test("shows what a method runs in parallel as parts of a frame, and where it waits", async ({ page }) => {
    const errors = await open(page, "parallel");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "OfferService", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"offer()\"))", flow = box + " > g.flow";
    await zoomToNode(page, box);
    await shot(page, "parallel", "sequence");
    await expectClean(page, "sequence of offer()");
    expect(await texts(page, flow + " > text.flow-alt-text")).toEqual(["par [in parallel]"]);
    expect(await texts(page, flow + " > text.flow-alt-guard")).toEqual(["[in parallel]", "[meanwhile]"]);
    expect(await texts(page, flow + " > text.flow-note-text")).toEqual(["waits for price(), count()"]);
    expect(await texts(page, flow + " > text.flow-ref-text")).toEqual(["Prices.price()", "Stock.count()", "Offers.next()", "Offers.save()"]);
    // Each part holds its ref; the last ref is below the frame.
    const boxes = (s) => page.locator(flow + " > " + s).evaluateAll((es) => es.map((e) => e.getBoundingClientRect().toJSON()));
    const parts = await boxes("path.flow-par"), refs = await boxes("rect.flow-ref");
    expect(parts.length).toBe(3);
    parts.forEach((p, i) => {
      expect(refs[i].top).toBeGreaterThan(p.top);
      expect(refs[i].bottom).toBeLessThan(p.bottom);
      expect(refs[i].right).toBeLessThan(p.right);
    });
    expect(refs[3].top).toBeGreaterThan(parts[2].bottom);
    expect(errors).toEqual([]);
  });

  test("forks an activity into what runs in parallel, and joins it where the method waits", async ({ page }) => {
    const errors = await open(page, "parallel");
    expect(await flyTo(page, await numberOf(page, "OfferService", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"offer()\"))", act = box + " > g.activity";
    await zoomToNode(page, box);
    await shot(page, "parallel", "activity");
    await expectClean(page, "activity of offer()");
    expect(await texts(page, act + " > text.act-guard")).toEqual(["waits: Future.get()"]);
    const boxes = (s) => page.locator(act + " > " + s).evaluateAll((es) => es.map((e) => e.getBoundingClientRect().toJSON()));
    const [fork, join] = await boxes("rect.act-bar"), nodes = await boxes("rect.act-node");
    // price(), count() and next() stand side by side between the bars,
    // each below a place of both; save() is behind them.
    const between = nodes.filter((n) => n.top > fork.bottom && n.bottom < join.top);
    expect(between.length).toBe(3);
    between.forEach((n) => [fork, join].forEach((b) => {
      expect((n.left + n.right) / 2).toBeGreaterThan(b.left);
      expect((n.left + n.right) / 2).toBeLessThan(b.right);
    }));
    expect(nodes.filter((n) => n.top > join.bottom).length).toBe(1);
    expect(errors).toEqual([]);
  });

  test("keeps the head of a loop clear, and opens a branch that ends at a handler", async ({ page }) => {
    const errors = await open(page, "parallel");
    expect(await flyTo(page, await numberOf(page, "OfferService", "component"))).toBe(true);
    const act = (name) => "#uml g.behaviour:has(> text.behaviour:text-is(\"" + name + "\")) > g.activity > ";
    const boxes = (s) => page.locator(s).evaluateAll((es) => es.map((e) => e.getBoundingClientRect().toJSON()));
    await zoomToNode(page, act("refresh()") + "rect.act-frame");
    await shot(page, "parallel", "loop");
    await expectClean(page, "activity of refresh()");
    // The fields beside the first step are higher than it.
    const [head] = await boxes(act("refresh()") + "rect.act-node.kind-loop"), fields = await boxes(act("refresh()") + "rect.act-object");
    expect(fields.length).toBe(4);
    fields.forEach((f) => expect(f.top).toBeGreaterThan(head.bottom));
    expect(await flyTo(page, await numberOf(page, "OfferService", "component"))).toBe(true);
    await zoomToNode(page, act("close()") + "rect.act-frame");
    await shot(page, "parallel", "handler");
    await expectClean(page, "activity of close()");
    expect(await page.locator(act("close()") + "polyline.act-exception").count()).toBe(1);
    expect(errors).toEqual([]);
  });

  test("leads the edges of an activity round the steps they do not belong to", async ({ page }) => {
    const errors = await open(page, "parallel");
    const h = await page.evaluate((n) => SDMAP_UML.place(n)[0].slice(-1)[0], await numberOf(page, "Rounds", "component"));
    expect(await flyTo(page, await numberOf(page, "Rounds", "component"))).toBe(true);
    await zoomToNode(page, "#uml g.behaviour:has(> text.behaviour:text-is(\"nested()\"))");
    await shot(page, "parallel", "rounds");
    await expectClean(page, "activity of nested()");
    // Jumps back, [done] and ends of branches, each with a step in its way.
    const through = await page.evaluate((h) => SDMAP_UML.activityFiles()[h].map((m) => {
      const lay = SDMAP_UML.activityLayout(h, m);
      return lay.edges.filter((e) => lay.nodes.some((n) => e.pts.some((q, i) => i > 0 &&
        Math.min(q[0], e.pts[i - 1][0]) < n.x + n.w / 2 - 1 && Math.max(q[0], e.pts[i - 1][0]) > n.x - n.w / 2 + 1 &&
        Math.min(q[1], e.pts[i - 1][1]) < n.y + n.h / 2 - 1 && Math.max(q[1], e.pts[i - 1][1]) > n.y - n.h / 2 + 1))).length;
    }), h);
    expect(through).toEqual([0, 0, 0, 0]);
    expect(errors).toEqual([]);
  });

  test("shows each guard of an activity where nothing covers it", async ({ page }) => {
    const errors = await open(page, "parallel");
    const h = await page.evaluate((n) => SDMAP_UML.place(n)[0].slice(-1)[0], await numberOf(page, "Guards", "component"));
    expect(await flyTo(page, await numberOf(page, "Guards", "component"))).toBe(true);
    await zoomToNode(page, "#uml g.behaviour:has(> text.behaviour:text-is(\"cases()\"))");
    await shot(page, "parallel", "guards");
    await expectClean(page, "activity of cases()");
    // For beside(), both(), cases() and many(): the guards, and how many of
    // them a node, an object or another guard covers or leave the frame.
    const { char_width, line_height, padding } = JSON.parse(/"metrics":({[^}]*})/.exec(fs.readFileSync(path.join(mapsDir, "parallel", "uml/map.js"), "utf8"))[1]);
    const guards = await page.evaluate(([h, cw, lh, p]) => SDMAP_UML.activityFiles()[h].map((m) => [SDMAP_UML.searchIndex().of.get(Number(m))[0], m]).sort().map(([, m]) => {
      const lay = SDMAP_UML.activityLayout(h, m);
      const box = (n) => [n.x - n.w / 2, n.y - n.h / 2, n.x + n.w / 2, n.y + n.h / 2];
      const boxes = lay.nodes.map(box).concat(lay.objects.map((o) => [o.x, o.y, o.x + o.w, o.y + o.h]));
      const texts = lay.edges.filter((e) => e.guard).map((e) => {
        const end = e.pts[e.pts.length - 1], [x, y] = e.label || [end[0] + p, end[1] - p], w = (e.guard.length + 2) * cw;
        return [e.anchor ? x - w : x, y - 0.75 * lh, e.anchor ? x : x + w, y];
      });
      const meet = (a, b) => a[0] < b[2] - 1 && b[0] < a[2] - 1 && a[1] < b[3] - 1 && b[1] < a[3] - 1;
      return [lay.edges.map((e) => e.guard).filter(Boolean).sort(), texts.filter((t, i) =>
        t[0] < lay.frame[0] || t[2] > lay.frame[0] + lay.frame[2] || boxes.concat(texts.slice(0, i)).some((b) => meet(t, b))).length];
    }), [h, char_width, line_height, padding]);
    expect(guards).toEqual([
      [["false", "true"], 0],
      [["false, true"], 0],
      [["case 1, case 2", "case 3, default"], 0],
      [["case 2", "case 4", "case LONG_NAME1", "case LONG_NAME3", "case LONG_NAME5"], 0],
    ]);
    expect(errors).toEqual([]);
  });

  test("shows a long condition whole, on two lines that cover nothing", async ({ page }) => {
    const errors = await open(page, "parallel");
    expect(await flyTo(page, await numberOf(page, "Conditions", "component"))).toBe(true);
    for (const [method, conditions] of [["loop()", 2], ["ways()", 3]]) {
      const activity = "#uml g.behaviour:has(> text.behaviour:text-is(\"" + method + "\")) > g.activity";
      await zoomToNode(page, activity + " > rect.act-frame");
      await shot(page, "parallel", "conditions-" + method.slice(0, 4));
      await expectClean(page, "activity of " + method);
      const [lines, covered] = await page.locator(activity).evaluate((g) => {
        const box = (e) => e.getBoundingClientRect();
        const lines = [...g.querySelectorAll("text.act-guard")];
        const others = lines.concat([...g.querySelectorAll("rect:not(.act-frame):not(.act-region), path.act-decision")]);
        const meet = (a, b) => a.left < b.right - 1 && b.left < a.right - 1 && a.top < b.bottom - 2 && b.top < a.bottom - 2;
        return [lines.map((t) => t.textContent), lines.flatMap((t) => others.filter((o) => o !== t && meet(box(t), box(o))).map((o) => t.textContent + " / " + (o.textContent || o.getAttribute("class"))))];
      });
      expect(covered).toEqual([]);
      const whole = lines.join("");
      expect(whole.split("arg1.getOwners().iterator().next().getName() != null").length - 1 +
        whole.split("StringUtils.isBlank(order.getCustomer().getBilling().getLastName())").length - 1, method).toBe(conditions);
    }
    expect(errors).toEqual([]);
  });
});

test.describe("messages", () => {
  test.skip(!maps.includes("messages"), "no messages map");

  // BillingServer.handle() serves Billing/Charge: the Invoice comes in and
  // starts it, the Receipt goes back to the caller.
  test("shows the messages an operation carries beside the bean that serves it, the response below the request", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "BillingServer", "component"))).toBe(true);
    await shot(page, "messages", "regions");
    await expectClean(page, "regions of BillingServer");
    const regions = "#uml g.box[data-h=\"" + (await page.evaluate(() => SDMAP_UML.selection().h)) + "\"] > g.regions";
    expect(await texts(page, regions + " > text.region-title")).toEqual(["Triggers"]);
    expect(await texts(page, regions + " text.contract-name")).toEqual(["Invoice", "Receipt"]);
    await expect(page.locator(regions + " > g.contract.shape-message")).toHaveCount(2);
    // Each message holds its structure below its name, named by a badge
    // until one zooms in.
    expect(await texts(page, regions + " text.struct-badge")).toEqual(["◇ 6 classes", "◇ 2 classes"]);
    const [invoice, receipt] = await page.locator(regions + " > g.contract").evaluateAll((gs) => gs.map((g) => g.getBoundingClientRect().toJSON()));
    expect(receipt.top).toBeGreaterThanOrEqual(invoice.bottom);
    // The request's line runs into handle(), solid as it starts it; the
    // response's line runs out of handle() back to the response.
    const lines = await page.locator(regions + " > line.region-link").evaluateAll((ls) =>
      ls.map((l) => ({ start: l.classList.contains("start"), x1: +l.getAttribute("x1"), x2: +l.getAttribute("x2") })));
    expect(lines.length).toBe(2);
    const [into, back] = lines[0].start ? lines : [lines[1], lines[0]];
    expect(into.start && !back.start).toBe(true);
    expect(into.x1).toBeLessThan(into.x2);
    expect(back.x1).toBeGreaterThan(back.x2);
    expect(errors).toEqual([]);
  });

  // The gRPC API's port on Services leads to Invoice, which starts
  // handle(), and back from Receipt, its response.
  test("leads a part's port to its bean's port and on to the messages beside the bean, level by level", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "BillingServer", "component"))).toBe(true);
    // The part's line ends at the bean's ball; the bean's own lines lead
    // from its port into the request and back from the response.
    const partFeeds = page.locator("#uml g.inner > g.feeds > path.feed");
    const beanFeeds = page.locator("#uml g.bean-feeds path.feed");
    const beanPorts = page.locator("#uml g.port.inner.bean");
    await expect(partFeeds).toHaveCount(1);
    await expect(beanFeeds).toHaveCount(2);
    await expect(beanPorts).toHaveCount(1);
    await expect(page.locator("#uml g.feeds.hairline")).toHaveCount(0);
    await shot(page, "messages", "feeds");
    expect(await partFeeds.evaluateAll((ps) => ps.map((p) => !!p.getAttribute("marker-end")))).toEqual([true]);
    const arrows = await beanFeeds.evaluateAll((ps) => ps.map((p) => [p.classList.contains("back"), !!p.getAttribute("marker-end"), !!p.getAttribute("marker-start")]));
    expect(arrows.sort()).toEqual([[false, true, false], [true, false, true]]);
    // The part's line ends where the bean's ball is.
    const meets = await page.evaluate(() => {
      const p = document.querySelector("#uml g.inner > g.feeds > path.feed");
      const end = p.getPointAtLength(p.getTotalLength()), m = p.getScreenCTM();
      const ball = document.querySelector("#uml g.port.inner.bean .ball").getBoundingClientRect();
      return [m.a * end.x + m.c * end.y + m.e, m.b * end.x + m.d * end.y + m.f, ball.left, ball.top + ball.height / 2];
    });
    expect(Math.abs(meets[0] - meets[2])).toBeLessThan(2);
    expect(Math.abs(meets[1] - meets[3])).toBeLessThan(2);
    // World coordinates of the start of the part's line: where the port
    // meets the part's border.
    const start = async () => page.evaluate(() => {
      const c = SDMAP_UML.stats().camera, st = document.getElementById("uml-stage").getBoundingClientRect();
      const p = document.querySelector("#uml g.inner > g.feeds > path.feed");
      const m = p.getScreenCTM(), q = p.getPointAtLength(0);
      return [c.x + (m.a * q.x + m.c * q.y + m.e - st.left) / c.k, c.y + (m.b * q.x + m.d * q.y + m.f - st.top) / c.k];
    });
    const first = await start();
    // Zooming out: the bean's port and lines go first; the part's line
    // stays where it was, full, then a hairline without an arrow, then
    // gone with the part's port.
    const states = [];
    let beanGone = false;
    for (let i = 0; i < 16 && states[states.length - 1] !== "none"; i++) {
      await zoomIn(page, 0.7);
      await expectClean(page, "zooming out of BillingServer, step " + i);
      if ((await beanPorts.count()) === 0) beanGone = true;
      if (beanGone) expect(await beanFeeds.count()).toBe(0);
      const n = await partFeeds.count();
      const state = n === 0 ? "none" : (await page.locator("#uml g.inner > g.feeds.hairline").count()) > 0 ? "hairline" : "full";
      if (state !== "full") expect(beanGone).toBe(true);
      if (state === "hairline") expect(await page.locator("#uml g.feeds path[marker-end], #uml g.feeds path[marker-start]").count()).toBe(0);
      if (n > 0) {
        const now = await start();
        expect(Math.abs(now[0] - first[0])).toBeLessThan(1);
        expect(Math.abs(now[1] - first[1])).toBeLessThan(1);
      }
      if (states[states.length - 1] !== state) states.push(state);
    }
    expect(states).toEqual(["full", "hairline", "none"].slice(["full", "hairline", "none"].indexOf(states[0])));
    expect(states[states.length - 1]).toBe("none");
    expect(errors).toEqual([]);
  });

  test("prepares a message in one step and shows the messages a request carries", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "charge()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    await shot(page, "messages", "activity");
    await expectClean(page, "activity of charge()");
    const words = await texts(page, box + " > text");
    // The builder's calls are one step, with the message it builds as
    // its output. The gRPC call is made by send(), deeper down: its
    // effect is the contract alone, without the messages it carries.
    expect(await page.locator(box + " > rect.act-node.kind-prepare").count()).toBe(1);
    expect(words).not.toContain("internal: Invoice.newBuilder()");
    // Zoomed in this far, the step shows its calls, and its label is the
    // tag at its top.
    expect(await page.locator("svg text", { hasText: "Prepare Invoice" }).count()).toBeGreaterThan(0);
    expect(await texts(page, box + " > text.act-effect-text")).toEqual(["billing.v1.Billing/Charge"]);
    expect(await page.locator(box + " > rect.act-object").count()).toBe(1);
    expect(errors).toEqual([]);
  });

  test("selects a message, a call and a class of a structure as themselves, with their data flow", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "charge()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    // Once something else is selected, the activity is found by its title.
    const charge = "#uml g.activity:has(> text.act-title:text-is(\"act charge()\"))";
    const panel = (selector) => texts(page, "#uml-panel " + selector);
    const pickText = async (selector, name) => {
      await page.locator(selector).filter({ hasText: new RegExp("^" + name.replace(/[.]/g, "\\.") + "$") }).first().click({ force: true });
      await settle(page);
      await expect(page.locator("#uml-panel h2")).toHaveText(name);
    };

    // The call: the operation, called by send() and served by handle().
    await pickText(charge + " > text.act-effect-text", "billing.v1.Billing/Charge");
    await expect(page.locator("#uml-panel h3.flow-dir.produced")).toHaveText("Called by (1)");
    await expect(page.locator("#uml-panel h3.flow-dir.consumed")).toHaveText("Served by (1)");

    // The messages show on the frame of the handler: the envelope of the
    // request, sent by send(), which no entry of the map reaches, and
    // received by the server's handle().
    expect(await flyTo(page, await numberOf(page, "BillingServer", "component"))).toBe(true);
    const handle = "#uml g.activity:has(> text.act-title:text-is(\"act handle()\"))";
    for (let i = 0; i < 4 && (await page.locator(handle + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, handle + " > rect.act-frame");
    await pickText(handle + " > text.act-effect-text", "Invoice");
    await expect(page.locator("#uml-panel h3.flow-dir.produced")).toHaveText("Sent by (1)");
    await expect(page.locator("#uml-panel h3.flow-dir.consumed")).toHaveText("Received by (1)");
    expect(await panel("ul.produced li")).toEqual(["no entry in the map requestssend()"]);
    expect(await panel("ul.consumed li")).toEqual(["billing.v1.Billing/Charge exposeshandle()"]);
    await shot(page, "messages", "flow-message");

    // A class in the envelope's structure: used in the Invoice. A double
    // click flies to its own box.
    // The body of the Invoice's envelope: the one before its name.
    const bodies = await page.locator(handle + " rect.struct-body").evaluateAll((all) => all.map((r) => {
      let n = r.nextElementSibling;
      while (n && !n.matches("text.act-effect-text")) n = n.nextElementSibling;
      return n && n.textContent;
    }));
    await zoomToNode(page, ":nth-match(" + handle + " rect.struct-body, " + (bodies.indexOf("Invoice") + 1) + ")");
    for (let i = 0; i < 4 && (await page.locator("text.struct-name").count()) === 0; i++) await zoomIn(page, 2);
    await pickText("text.struct-name", "Customer");
    // The panel loads this list once it shows the class.
    await expect(page.locator("#uml-panel h3.flow-used")).toHaveText("Used in (1)");
    expect(await panel("h3.flow-used + ul li")).toEqual(["Invoice"]);
    // Selected in each structure on screen: the envelope on the frame and
    // the Invoice beside the bean.
    expect(await page.locator("rect.struct-box.selected").count()).toBeGreaterThan(0);
    const before = await page.evaluate(() => SDMAP_UML.stats().camera);
    await page.locator("text.struct-name").filter({ hasText: /^Customer$/ }).first().dblclick({ force: true });
    await settle(page);
    expect(await page.evaluate(() => SDMAP_UML.stats().camera)).not.toEqual(before);
    expect(await page.evaluate(() => SDMAP_UML.selection().element)).toBe(await numberOf(page, "Customer"));
    expect(errors).toEqual([]);
  });

  test("shows the messages of a served gRPC method on the frame of its activity", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "BillingServer", "component"))).toBe(true);
    // The behaviour box of an entry is named after what it serves.
    const box = "#uml g.behaviour:has(> g.activity > text.act-title:text-is(\"act handle()\")) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    await shot(page, "messages", "served");
    await expectClean(page, "activity of handle()");
    // The request comes in on the left border, the response goes out on
    // the right one, each an envelope.
    const borders = await page.evaluate(() => {
      const files = SDMAP_UML.activityFiles(), out = [];
      Object.keys(files).sort().forEach((f) => files[f].forEach((m) => {
        SDMAP_UML.activityLayout(f, m).borders.forEach((b) => { if (b.text.effect) out.push([b.text.effect[0], b.text.effect[2], b.input]); });
      }));
      return out;
    });
    expect(borders).toEqual(expect.arrayContaining([["Invoice", "message", true], ["Receipt", "message", false]]));
    expect(await texts(page, box + " > text.act-effect-text")).toEqual(expect.arrayContaining(["Invoice", "Receipt"]));
    expect(errors).toEqual([]);
  });

  test("zooms into the structure of a message in its envelope", async ({ page }) => {
    const errors = await open(page, "messages");
    expect(await flyTo(page, await numberOf(page, "BillingServer", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> g.activity > text.act-title:text-is(\"act handle()\")) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    // Deep inside, the page draws on a second SVG (see camera in uml.js),
    // so the structure is looked for on the whole page.
    const names = () => texts(page, "text.struct-name");
    // With the activity on screen, the class diagrams of the Invoice and
    // the Receipt are in their envelopes.
    await shot(page, "messages", "structure-1-frame");
    expect(await page.locator(box + " rect.struct-body").count()).toBe(2);
    // Closer, in the envelope: one flat class diagram, each class once,
    // all at one size: Money hangs on Invoice.total and on Line, one box.
    await zoomToNode(page, box + " rect.struct-body");
    for (let i = 0; i < 4 && (await page.locator("text.struct-name").count()) === 0; i++) await zoomIn(page, 2);
    await shot(page, "messages", "structure-2-envelope");
    const shown = await names();
    expect(shown).toEqual(expect.arrayContaining(["Invoice", "Customer", "Line", "Money", "Invoice.Status", "Address"]));
    // Each structure on screen (the Receipt's and those beside the bean
    // too) has Money once.
    const perStructure = await page.locator("g.struct").evaluateAll((gs) => gs.map((g) => [...g.querySelectorAll("text.struct-name")].filter((t) => t.textContent === "Money").length));
    expect(perStructure.filter((n) => n > 1)).toEqual([]);
    expect(await texts(page, "text.struct-stereotype")).toEqual(expect.arrayContaining(["«message»", "«enumeration»"]));
    expect(await texts(page, "text.struct-label")).toEqual(expect.arrayContaining(["customer 0..1", "lines 0..*", "status 1"]));
    expect(await texts(page, "tspan.struct-type.ref")).toEqual(expect.arrayContaining(["Customer", "repeated Line", "Money"]));
    expect(await texts(page, "tspan.struct-type:not(.ref)")).toContain("Timestamp");
    // Into the Address: its fields read.
    await zoomToNode(page, "rect.struct-box.kind-message:not(.root)");
    await shot(page, "messages", "structure-3-class");
    await expectClean(page, "structure of Invoice");
    // The Receipt refers to itself: named once, with ↻, not opened again.
    const receipt = await page.evaluate(() => {
      const files = SDMAP_UML.activityFiles(), out = [];
      Object.keys(files).sort().forEach((f) => files[f].forEach((m) => {
        SDMAP_UML.activityLayout(f, m).borders.forEach((b) => { if (b.text.effect && b.text.effect[0] === "Receipt") out.push(b.h); });
      }));
      return out;
    });
    expect(receipt.length).toBeGreaterThan(0);
    // Its structure refers to itself: a dashed back edge.
    const back = await page.evaluate(() => SDMAP_UML.structureOf("grpc billing.v1.Receipt").edges.filter((e) => e[0] === "back").length);
    expect(back).toBe(1);
    expect(errors).toEqual([]);
  });
});

test.describe("many classes", () => {
  test.skip(!maps.includes("many-classes"), "no many-classes map");

  test("opens a class diagram with its nearest classes and shows all of them on a click", async ({ page }) => {
    const errors = await open(page, "many-classes");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "open()"))).toBe(true);
    // Beside it, the row shows the data model of a table that it reads.
    const struct = 'g.struct:has(> g.struct-switch > text:text-matches("class"))';
    const line = struct + " > g.struct-switch > text", classes = page.locator(struct + " > g.struct-class");
    for (let i = 0; i < 8 && (await page.locator(line).count()) === 0; i++) {
      await zoomToNode(page, (await page.locator("rect.struct-frame").count()) ? "rect.struct-frame" : "g.flow > rect.flow-ref");
    }
    // Playwright's own click does not see through to the layer of inner flows.
    const press = async () => {
      const b = await page.locator(struct + " > g.struct-switch").boundingBox();
      await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
      await settle(page);
    };
    // The box of the parameters is one of the 60.
    expect(await texts(page, line)).toEqual(["Show 41 more classes"]);
    await expect(classes).toHaveCount(60);
    await press();
    await shot(page, "many-classes", "all");
    await expectClean(page, "all classes of find()");
    expect(await texts(page, line)).toEqual(["Show only the nearest 60 classes"]);
    await expect(classes).toHaveCount(101);
    await press();
    await expect(classes).toHaveCount(60);
    // Zoomed in on one class, it draws no more than what is there.
    await zoomToNode(page, "g.struct-class");
    expect(await classes.count()).toBeLessThan(20);
    expect(errors).toEqual([]);
  });

  test("counts the tables that a data model does not show, too", async ({ page }) => {
    const errors = await open(page, "many-classes");
    expect(await flyTo(page, await numberOf(page, "open()"))).toBe(true);
    const badges = "#uml text.struct-badge";
    for (let i = 0; i < 10 && (await page.locator(badges).count()) === 0; i++) await zoomIn(page, 1.3);
    expect(await texts(page, badges)).toEqual(["◇ 70 tables"]);
    expect(errors).toEqual([]);
  });

  test("opens a data model with its nearest tables and shows all of them on a click", async ({ page }) => {
    const errors = await open(page, "many-classes");
    const table = '#uml g.box.kind-table:has(> g.text > text.name:text-is("table0"))';
    const model = table + " > g.table-model", line = model + " g.struct-switch > text", tables = page.locator(model + " g.struct-class");
    await zoomToNode(page, "#uml g.port.required:has(text:text-matches(\"^Database\"))");
    for (let i = 0; i < 8 && (await page.locator(table).count()) === 0; i++) await zoomIn(page, 1 / 1.4);
    await zoomUntil(page, table, line, 8);
    expect(await texts(page, line)).toEqual(["Show 40 more tables"]);
    const press = async () => {
      const b = await page.locator(model + " g.struct-switch").boundingBox();
      await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
      await settle(page);
    };
    await zoomToNode(page, model + " > g.struct");
    await expect(tables).toHaveCount(30);
    await press();
    await zoomToNode(page, model + " > g.struct");
    await shot(page, "many-classes", "all-tables");
    await expectClean(page, "all tables of table0");
    expect(await texts(page, line)).toEqual(["Show only the nearest 30 tables"]);
    await expect(tables).toHaveCount(70);
    await press();
    await expect(tables).toHaveCount(30);
    expect(errors).toEqual([]);
  });
});

test.describe("long names", () => {
  test.skip(!maps.includes("long-names"), "no long-names map");

  test("shows long names in activities in full, in more lines", async ({ page }) => {
    const errors = await open(page, "long-names");
    expect(await flyTo(page, await numberOf(page, "registerOwnerWithPets()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.act-frame");
    await shot(page, "long-names", "activity");
    await expectClean(page, "activity of registerOwnerWithPets()");
    const words = await texts(page, box + " > text.act-text");
    expect(words.filter((w) => w.includes("…"))).toEqual([]);
    // The call: its bean on one line, the method on the next two.
    expect(joined(words)).toContain("OwnerWithPetsAndVisitsJpaRepository.findOwnersWithPetsAndVisitsByLastNameAndCity()");
    // The parameter on the frame's border, by its simple name, longer than
    // an object is wide.
    expect(joined(words)).toContain("OwnerRegistrationRequestWithPets");
    expect(errors).toEqual([]);
  });

  test("shows long names in sequences in full, in more lines", async ({ page }) => {
    const errors = await open(page, "long-names");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "registerOwnerWithPets()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.flow";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.flow-head-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.flow-ref");
    await shot(page, "long-names", "sequence");
    await expectClean(page, "sequence of registerOwnerWithPets()");
    const heads = await texts(page, box + " > text.flow-head-text");
    expect(heads.filter((w) => w.includes("…"))).toEqual([]);
    expect(joined(heads)).toContain("OwnerRegistrationAndAppointmentSchedulingService");
    const ref = await texts(page, box + " > text.flow-ref-text");
    expect(joined(ref)).toBe("OwnerWithPetsAndVisitsJpaRepository.findOwnersWithPetsAndVisitsByLastNameAndCity()");
    expect(errors).toEqual([]);
  });
});

test.describe("behaviours zoom", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  const box = "#uml g.behaviour:has(> text.selected) > g.activity";
  // An activity drawn inside a node, by its title (or the start of it, as
  // a narrow activity cuts it).
  const act = (title) => "#uml-deep g.activity:has(> text.act-title:has-text(\"act " + title + "\"))";

  async function openImport(page) {
    expect(await flyTo(page, await numberOf(page, "importOwners()"))).toBe(true);
    for (let i = 0; i < 4 && (await page.locator(box + " > text.act-text").count()) === 0; i++) await zoomIn(page, 2);
  }

  // Into the internal step check() of importOwners(), then into the
  // helper's activity.
  async function openCheck(page) {
    await openImport(page);
    const steps = "#uml-deep g.act-steps";
    await zoomUntil(page, box + " > .act-node", steps + " > rect.kind-step.helper", 8);
    expect(await texts(page, steps + " text.act-text")).toContain("check()");
    await zoomUntil(page, steps + " > rect.kind-step.helper", act("check()"), 8);
  }

  test("zooms into an internal step, a helper and its recursion", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await openCheck(page);
    const check = act("check()");
    expect(await texts(page, check + " > text.act-text")).toContain("OwnerRepository.query2()");
    expect(await texts(page, check + " > text.act-text")).toContain("λ");
    await shot(page, "behaviours", "zoom-helper");
    await expectClean(page, "helper check() inside importOwners()");

    // query2() reads the table owners: the table stands left of it as an
    // input, and query2() opens nothing. A click on it selects it, a double
    // click jumps to it, and Back returns into the room.
    expect(await texts(page, check + " > text.act-effect-text")).toEqual(["owners"]);
    expect(await texts(page, check + " > text.act-effect-tech")).toEqual(["sql · +1 join"]);
    await expect(page.locator(check + " > path.act-effect:not(.deep)")).toHaveCount(1);
    // Near enough to the action that it fills half the screen, so that
    // the frame of check() and its title stay drawn.
    await zoomToNode(page, check + " > rect.act-node.kind-action");
    await zoomIn(page, 0.5);
    const inCheck = await page.evaluate(() => SDMAP_UML.room());
    expect(inCheck).not.toBe(null);
    const before = await page.evaluate(() => SDMAP_UML.stats().camera);
    const q2 = page.locator(check + " > text.act-text", { hasText: "OwnerRepository.query2()" });
    // The layer lets events through to the map; the page finds the node
    // under a click itself.
    const qb = await q2.boundingBox();
    await page.mouse.click(qb.x + qb.width / 2, qb.y + qb.height / 2);
    await expect(page.locator("#uml-panel h2")).toHaveText("query2()");
    expect(await page.evaluate(() => SDMAP_UML.room())).toBe(inCheck);
    await page.mouse.dblclick(qb.x + qb.width / 2, qb.y + qb.height / 2);
    await page.waitForFunction(() => !SDMAP_UML.stats().flying && SDMAP_UML.room() === null);
    await settle(page);
    await page.goBack();
    await page.waitForFunction((r) => SDMAP_UML.room() === r, inCheck);
    await settle(page);
    const after = await page.evaluate(() => SDMAP_UML.stats().camera);
    expect(after.k).toBeCloseTo(before.k, 6);
    await expect(page.locator(check + " > text.act-title")).toHaveCount(1);

    // check() calls itself: its step shows "↻". This is far past the
    // map's own zoom limit: only the layer of inner activities shows.
    await zoomUntil(page, check + " > .act-node", "#uml-deep g.act-steps >> nth=-1 >> rect.kind-step.helper", 8);
    await zoomUntil(page, "#uml-deep g.act-steps >> nth=-1 >> rect.kind-step.helper", "#uml-deep text.act-recursive", 8);
    await expect(page.locator("#uml-deep text.act-recursive").first()).toHaveText("↻");
    // The camera is in rooms: only the layer of inner activities shows.
    expect(await page.evaluate(() => SDMAP_UML.room())).toMatch(/^[0-9a-f]+:\d+(\/s?\d+)+$/);
    await expect(page.locator("#uml.deep-only")).toHaveCount(1);
    await shot(page, "behaviours", "zoom-recursion");
    await expectClean(page, "recursive call of check()");

    // The link names the room; opened anew, the page goes back into it.
    const room = await page.evaluate(() => SDMAP_UML.room());
    expect(decodeURIComponent(page.url())).toContain("in=" + room);
    const url = page.url();
    await page.goto("about:blank");
    await page.goto(url);
    await page.waitForFunction((r) => window.SDMAP_UML && SDMAP_UML.room() === r, room, { timeout: 15000 });
    await settle(page);
    await expect(page.locator("#uml-deep text.act-recursive").first()).toHaveText("↻");
    // The selection, query2() picked in a room, is restored there too.
    await expect(page.locator("#uml-panel h2")).toHaveText("query2()");
    // A link to a room without a selection also starts from the
    // behaviour box and goes into the room.
    expect(url).toContain("element=");
    await page.goto("about:blank");
    await page.goto(url.replace(/element=[^&]*&?/, ""));
    await page.waitForFunction((r) => window.SDMAP_UML && SDMAP_UML.room() === r, room, { timeout: 15000 });
    await settle(page);

    // Zoomed out, the camera leaves the rooms again, back to the map.
    for (let i = 0; i < 40 && (await page.evaluate(() => SDMAP_UML.room())) !== null; i++) await zoomIn(page, 0.25);
    expect(await page.evaluate(() => SDMAP_UML.room())).toBe(null);
    await expect(page.locator("#uml.deep-only")).toHaveCount(0);
    expect(page.url()).not.toContain("in=");
    expect(errors).toEqual([]);
  });

  test("shows effects further in and opens calls of classes that are no beans", async ({ page }) => {
    const errors = await open(page, "behaviours");
    expect(await flyTo(page, await numberOf(page, "operation02()"))).toBe(true);
    for (let i = 0; i < 4 && (await page.locator(box + " text.act-text").count()) === 0; i++) await zoomIn(page, 2);
    // operation02() calls Audit.log() of a class that is no bean, which
    // sends to Kafka only through send(): the topic stands right of the
    // step, light, as an effect further in.
    expect(await texts(page, box + " > text.act-effect-text.deep")).toEqual(["audit"]);
    expect(await texts(page, box + " > text.act-effect-tech")).toEqual(["kafka · deeper"]);
    await expect(page.locator(box + " > line.act-ext.deep")).toHaveCount(1);
    await shot(page, "behaviours", "effect-deeper");
    await expectClean(page, "deep effect of operation02()");

    // The step opens Audit.log() from Audit's own file; there send() leaves
    // by the topic itself.
    const steps = "#uml-deep g.act-steps";
    await zoomUntil(page, box + " > .act-node", steps + " > rect.kind-step.helper", 8);
    // The only step fills the node, so it opens as soon as it is shown.
    expect(await texts(page, steps + " text.act-tag")).toEqual(["Audit.log()"]);
    await zoomUntil(page, steps + " > rect.kind-step.helper", act("Audit.log()"), 8);
    const log = act("Audit.log()");
    expect(await texts(page, log + " > text.act-effect-text:not(.deep)")).toEqual(["audit"]);
    expect(await texts(page, log + " > text.act-effect-tech")).toEqual(["kafka"]);
    await shot(page, "behaviours", "effect-direct");
    await expectClean(page, "Audit.log() inside operation02()");
    expect(errors).toEqual([]);
  });

  test("selects a table as a whole and shows who reads it, from its entry", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await openCheck(page);
    const check = act("check()");
    // The table is drawn in the layer of inner activities, which lets
    // pointer events through to the map, which picks.
    // query2() also joins the owners' visits: one of the owners' joins,
    // not an effect of its own.
    expect(await texts(page, check + " > text.act-effect-text")).not.toContain("visits");
    expect(await texts(page, check + " > text.act-effect-tech")).toContain("sql · +1 join");
    await page.locator(check + " > text.act-effect-text").filter({ hasText: /^owners$/ }).click({ force: true });
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("owners");
    await expect(page.locator("#uml-panel h3.flow-dir.consumed")).toHaveText("Read by (1)");
    await expect(page.locator("#uml-panel h3.flow-dir.produced")).toHaveCount(0);
    const read = await texts(page, "#uml-panel ul.consumed li");
    expect(read.length).toBe(1);
    // It names the table itself.
    expect(read[0]).toMatch(/^POST \/import reads direct(?! and)/);
    expect(read[0]).toContain("query2()");
    await expect(page.locator(check + " > path.act-effect.selected")).toHaveCount(1);
    await shot(page, "behaviours", "flow-table");
    // The entry is a link that flies to it.
    await page.locator("#uml-panel ul.consumed a.jump").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("POST /import");
    expect(errors).toEqual([]);
  });

  test("lands where it flies to when a flight starts in a room", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await openCheck(page);
    for (let i = 0; i < 4 && (await page.evaluate(() => SDMAP_UML.room())) === null; i++) await zoomToNode(page, act("check()"));
    expect(await page.evaluate(() => SDMAP_UML.room())).not.toBe(null);
    const target = await numberOf(page, "importOwners()");

    // The frames of the flight run by hand: one just after the start, while
    // the camera is still deep enough that the redraw after it enters a
    // room again, then the last one straight away, as when a busy browser
    // skips frames. Their times count from the start of the flight, however
    // long the test takes to get to them.
    await page.evaluate((n) => {
      window.__frames = [];
      window.__raf = window.requestAnimationFrame;
      window.requestAnimationFrame = (f) => {
        window.__start ??= performance.now();
        return window.__frames.push(f);
      };
      const place = SDMAP_UML.place(n);
      SDMAP_UML.flyTo(place[0], place[1], () => { window.__landed = true; });
    }, target);
    await page.waitForFunction(() => window.__frames.length > 0);
    const frame = (at) => page.evaluate((at) => {
      window.__frames.splice(0).forEach((f) => f(window.__start + at));
    }, at);
    await frame(20);
    await expect.poll(() => page.evaluate(() => SDMAP_UML.room()), { message: "room entered during the flight" }).not.toBe(null);
    await frame(10000);
    await page.evaluate(() => { window.requestAnimationFrame = window.__raf; });
    expect(await page.evaluate(() => window.__landed)).toBe(true);
    await settle(page);
    const landed = await page.evaluate(() => SDMAP_UML.stats().camera);

    // A second flight to the same place, frame by frame, ends at the same
    // camera.
    await flyTo(page, target);
    const again = await page.evaluate(() => SDMAP_UML.stats().camera);
    expect(landed.k).toBeCloseTo(again.k, 6);
    expect(landed.x).toBeCloseTo(again.x, 6);
    expect(landed.y).toBeCloseTo(again.y, 6);
    expect(errors).toEqual([]);
  });

  // Where the map point under the mouse is now, in the camera's units.
  const under = (page, x, y) => page.evaluate(([x, y]) => {
    const c = SDMAP_UML.stats().camera, r = document.getElementById("uml-stage").getBoundingClientRect();
    return { x: c.x + (x - r.left) / c.k, y: c.y + (y - r.top) / c.k, k: c.k, room: SDMAP_UML.room() };
  }, [x, y]);

  test("keeps what it drags under the mouse when it leaves a room", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await openCheck(page);
    const check = act("check()");
    await zoomToNode(page, check + " > rect.act-node.kind-action");
    await zoomIn(page, 0.5);
    const inCheck = await page.evaluate(() => SDMAP_UML.room());
    expect(inCheck).not.toBe(null);
    const label = page.locator(check + " > text.act-text", { hasText: "OwnerRepository.query2()" });
    const box = await page.locator("#uml").boundingBox();
    const x = box.x + box.width / 2, y = box.y + box.height / 2;
    const start = await label.boundingBox();
    await page.mouse.move(x, y);
    await page.mouse.down();
    // Down in steps, each held until the redraw after it: the camera
    // leaves the room on the way, and the label follows the mouse.
    let left = 0;
    for (let i = 1; i <= 25 && left < 2; i++) {
      await page.mouse.move(x, y + 20 * i);
      await page.waitForFunction(() => !SDMAP_UML.stats().redraw);
      if ((await page.evaluate(() => SDMAP_UML.room())) !== inCheck) left++;
      const now = await label.boundingBox();
      expect(now, "label after " + 20 * i + " px").not.toBe(null);
      expect(Math.abs(now.x - start.x), "label x after " + 20 * i + " px").toBeLessThan(1);
      expect(Math.abs(now.y - (start.y + 20 * i)), "label y after " + 20 * i + " px").toBeLessThan(1);
    }
    expect(left, "steps outside the room").toBe(2);
    await page.mouse.up();
    expect(errors).toEqual([]);
  });

  test("keeps what it drags under the mouse when the wheel zooms during the drag", async ({ page }) => {
    const errors = await open(page, "behaviours");
    const box = await page.locator("#uml").boundingBox();
    const x = box.x + box.width / 2, y = box.y + box.height / 2;
    await page.mouse.move(x, y);
    await page.mouse.down();
    await page.mouse.move(x + 50, y + 30);
    const grabbed = await under(page, x + 50, y + 30);
    await page.mouse.wheel(0, -300);
    await page.waitForFunction((k) => SDMAP_UML.stats().camera.k !== k, grabbed.k);
    await page.mouse.move(x + 80, y + 50);
    await page.mouse.move(x + 50, y + 30);
    const now = await under(page, x + 50, y + 30);
    expect(now.room).toBe(grabbed.room);
    expect(Math.abs(now.x - grabbed.x) * now.k, "x on screen").toBeLessThan(1);
    expect(Math.abs(now.y - grabbed.y) * now.k, "y on screen").toBeLessThan(1);
    await page.mouse.up();
    expect(errors).toEqual([]);
  });

  test("selects the nodes of activities at every depth with a click", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await loadSearch(page);
    await openImport(page);
    // The clicks change the selection, which the selector of the box needs:
    // they come after the zoom.
    await zoomToNode(page, box + " > .act-node");
    const kinds = new Set(await expectSelectable(page, "internal step of importOwners()"));
    await zoomToNode(page, "#uml-deep g.act-steps > rect.kind-step.helper");
    (await expectSelectable(page, "helper check()")).forEach((k) => kinds.add(k));
    // Into the helper's activity until the camera is in it as a room, where
    // the map is hidden and only the layer shows.
    for (let i = 0; i < 4 && (await page.evaluate(() => SDMAP_UML.room())) === null; i++) await zoomToNode(page, "#uml-deep g.activity");
    expect(await page.evaluate(() => SDMAP_UML.room())).not.toBe(null);
    (await expectSelectable(page, "room of check()")).forEach((k) => kinds.add(k));
    expect([...kinds].sort()).toEqual(expect.arrayContaining(["behaviour", "deep node", "node"]));
    // Beside the nodes, a click in the room picks the method of its activity.
    const corner = await page.locator("#uml-stage").boundingBox();
    await page.mouse.click(corner.x + corner.width - 5, corner.y + corner.height - 5);
    expect(await page.evaluate(() => SDMAP_UML.selection()), "room background").not.toBe(null);
    expect(errors).toEqual([]);
  });

  test("zooms into a lambda and into an action of another bean", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await openCheck(page);
    await zoomUntil(page, act("check()") + " > rect.act-node.kind-lambda", act("λ"), 8);
    expect((await texts(page, act("λ") + " text.act-text")).join(" ")).toMatch(/List\.add\(\)/);
    await shot(page, "behaviours", "zoom-lambda");
    await expectClean(page, "lambda inside check()");

    // An action draws the activity of another bean's behaviour, from that
    // bean's file.
    await openImport(page);
    expect(await texts(page, box + " > text.act-text")).toContain("OwnerRepository.query1()");
    const query = act("OwnerRepos");
    await zoomUntil(page, box + " > rect.act-node.kind-action >> nth=0", query, 8);
    expect(await texts(page, query + " > text.act-guard")).toContain("found()");
    await shot(page, "behaviours", "zoom-action");
    await expectClean(page, "action query1() inside importOwners()");
    expect(errors).toEqual([]);
  });
});

test.describe("aspects", () => {
  test.skip(!maps.includes("aspects"), "no aspects map");

  const show = "#uml g.behaviour:has(> text.behaviour:text-is(\"show(long): String\"))";

  // The sample app, where AuditFilter (code of the application, order 10)
  // and Spring Security run round GET /owners/{id}, a transaction round
  // every method of OwnerService and a cache round
  // OwnerRepository.findById. The filter, whose flow the map knows, is a
  // bracket round the activity; what a framework provides is a text.
  test("shows what intercepts an endpoint and its call of a transactional service", async ({ page }) => {
    const errors = await open(page, "aspects");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, show);
    await zoomToNode(page, show + " > g.activity");
    await shot(page, "aspects", "activity");
    await expectClean(page, "activity of GET /owners/{id} with what intercepts it");
    const activity = show + " > g.activity";
    expect((await texts(page, activity + " text.act-aspect-text")).join(" ")).toContain("AuditFilter.doFilter");
    expect(await page.locator(activity + " .act-bracket").count()).toBeGreaterThan(0);
    const text = (await down(page, activity + " text")).join(" ");
    expect(text).toMatch(/also:.*Security/);
    expect(text).toMatch(/also: Transactions/);
    expect(await page.locator(activity + " rect.act-aspect").count()).toBe(0);
    expect(errors).toEqual([]);
  });

  // The filter sends each request to a topic and writes some to a table:
  // these effects have a frame of their own, which no line leads into,
  // above the one of what show itself brings about.
  test("shows the effects of code in front in a frame of their own", async ({ page }) => {
    const errors = await open(page, "aspects");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    const regions = "#uml g.regions:has(text.contract-name:text-is(\"denials1\"))";
    await expect(page.locator(regions)).toHaveCount(1);
    expect(await texts(page, regions + " > text.region-title.group")).toEqual(["Effects of code in front", "Uses & effects"]);
    expect(await texts(page, regions + " > g.contract:has(text:text-is(\"denials1\")) text.contract-tech")).toEqual(["possible · sql · deeper"]);
    const [front, own] = await page.locator(regions + " > rect.region").evaluateAll((rects) => rects.slice(-2).map((r) => {
      const b = r.getBoundingClientRect();
      return { left: b.left, top: b.top, bottom: b.bottom };
    }));
    expect(front.bottom).toBeLessThan(own.top);
    const ends = await page.locator(regions + " > .region-link.group[marker-end]").evaluateAll((lines) => lines.map((l) => l.getBoundingClientRect().bottom));
    expect(ends.length).toBe(1);
    expect(ends[0]).toBeGreaterThan(own.top);
    await shot(page, "aspects", "effects-in-front");
    expect(errors).toEqual([]);
  });

  // show also calls audit.v1.Audit/Record over gRPC through a channel
  // whose client interceptor runs round the call. The map does not say at
  // which step it does so: the call stands at the edge, and a text at the
  // activity names what it passes.
  test("names the client's interceptor of a call that leaves code at an unknown step", async ({ page }) => {
    const errors = await open(page, "aspects");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, show);
    await zoomToNode(page, show + " > g.activity");
    const activity = show + " > g.activity";
    await expect(page.locator(activity + " > text.act-effect-text:text-is(\"audit.v1.Audit/Record\")")).toHaveCount(1);
    expect((await down(page, activity + " text")).join(" ")).toContain("at audit.v1.Audit/Record: TracingInterceptor.interceptCall");
    expect(errors).toEqual([]);
  });

  test("shows the same in the sequence of the endpoint as in its activity", async ({ page }) => {
    const errors = await open(page, "aspects");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "OwnerController", "component"))).toBe(true);
    await zoomToNode(page, show);
    await zoomToNode(page, show + " > g.flow");
    await shot(page, "aspects", "sequence");
    await expectClean(page, "sequence of GET /owners/{id} with what intercepts it");
    const flow = show + " > g.flow";
    expect((await texts(page, flow + " text.act-aspect-text")).join("").replace(/ /g, "")).toContain("AuditFilter.doFilter");
    const text = (await down(page, flow + " text")).join(" ");
    expect(text).toMatch(/also:.*Security/);
    expect(text).toMatch(/also: Transactions/);
    // The bracket round the flow starts below the heads of the lifelines (its line
    // is 2 pixels wide), left of the ref to OwnerService.welcome.
    const outer = await page.locator(flow + " .act-bracket").first().boundingBox();
    const head = await page.locator(flow + " > rect.flow-head").first().boundingBox();
    const ref = await page.locator(flow + " > rect.flow-ref").first().boundingBox();
    expect(outer.y).toBeGreaterThan(head.y + head.height - 2);
    expect(ref.x).toBeGreaterThan(outer.x);
    expect(errors).toEqual([]);
  });

  // Advice round OwnerRepository.findAll archives owners before and after
  // it goes on; another one of the same class does so after it. The
  // bracket of the first holds a step for each part, the other is a step
  // behind the call.
  test("shows what advice does before and after a call as steps", async ({ page }) => {
    const errors = await open(page, "aspects");
    const box = '#uml g.behaviour:has(> text.behaviour:text-is("all(): List<Owner>"))', activity = box + " > g.activity";
    expect(await flyTo(page, await numberOf(page, "OwnerService", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, activity);
    await expect.poll(() => page.locator(activity + " .act-bracket").count()).toBe(1);
    await shot(page, "aspects", "steps-of-advice");
    await expectClean(page, "activity with the steps of advice");
    // Of two methods of one class, the one round the call is outside.
    const steps = (await down(page, activity + " text.act-text")).filter((t) => /proceed|done|findAll/.test(t));
    expect(steps).toEqual(["before proceed()", "OwnerRepository.findAll()", "TimingAspect.done", "after proceed()"]);

    // A step opens the activity of the advice.
    const advice = '#uml-deep g.activity:has(> text.act-title:has-text("act TimingAspect.time before proceed()"))';
    await zoomUntil(page, activity + " > rect.act-node.aspect >> nth=1", advice, 8);
    await shot(page, "aspects", "step-of-advice");
    expect(await texts(page, advice + " > text.act-text")).toContain("OwnerRepository.archiveInactive()");
    expect(errors).toEqual([]);
  });

  // Advice round OwnerRepository.findAll archives owners before and after
  // it goes on; another one does so after it. Each is a row of the sequence, and
  // its own sequence has the methods that run where it goes on.
  test("shows advice round the call it intercepts, and where it goes on", async ({ page }) => {
    const errors = await open(page, "aspects");
    await page.selectOption("#uml-flow-mode", "sequence");
    const refs = async (box) => (await texts(page, box + " > g.flow > text.flow-ref-text")).join("").replace(/ /g, "");
    const box = (name) => `#uml g.behaviour:has(> text.behaviour:text-is("${name}"))`;

    expect(await flyTo(page, await numberOf(page, "OwnerService", "component"))).toBe(true);
    await zoomToNode(page, box("all(): List<Owner>"));
    await zoomToNode(page, box("all(): List<Owner>") + " > g.flow");
    const archive = "OwnerRepository.archiveInactive():int", all = "OwnerRepository.findAll():List<Owner>";
    await expect.poll(() => refs(box("all(): List<Owner>"))).toBe(all);
    await expectClean(page, "sequence with advice");
    await shot(page, "aspects", "advice-round-call");
    const flow = box("all(): List<Owner>") + " > g.flow";
    expect(await page.locator(flow + " .act-bracket").count()).toBe(1);
    const rows = (await down(page, flow + " > text")).filter((t) => /proceed|done|findAll\(\):$/.test(t));
    expect(rows).toEqual(["before proceed()", "OwnerRepository.findAll():", "TimingAspect.done", "after proceed()"]);

    expect(await flyTo(page, await numberOf(page, "TimingAspect", "component"))).toBe(true);
    await zoomToNode(page, box("time()"));
    await zoomToNode(page, box("time()") + " > g.flow");
    await shot(page, "aspects", "advice");
    await expectClean(page, "sequence of advice");
    expect(await texts(page, box("time()") + " > g.flow > text.flow-alt-text")).toEqual(["alt proceed → 2 methods"]);
    expect(await refs(box("time()"))).toBe(archive + all + "OwnerRepository.findById(id:long):Optional<Owner>" + archive);
    expect(errors).toEqual([]);
  });
});

test.describe("frames", () => {
  test.skip(!maps.includes("frames"), "no frames map");

  test("says what no code in the map does as only possible where some of it was not read", async ({ page }) => {
    // The map as it comes where a class file could not be read.
    await page.addInitScript(() => {
      let api;
      Object.defineProperty(window, "SDMAP_UML", {
        configurable: true,
        get: () => api,
        set: (value) => {
          const map = value.map;
          value.map = (d) => map(Object.assign(d, { unread: true }));
          api = value;
        },
      });
    });
    const errors = await open(page, "frames");
    await page.selectOption("#uml-flow-mode", "sequence");
    const box = '#uml g.behaviour:has(> text.behaviour:text-is("sell()"))';
    expect(await flyTo(page, await numberOf(page, "SaleService", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.flow");
    await expect.poll(() => texts(page, box + " > g.flow > text.flow-note-text")).toEqual(
      ["λ", "possibly no implementation in the map"]);
    await expectClean(page, "sequence of a map that was not read in full");
    await shot(page, "frames", "sequence-unread");
    expect(errors).toEqual([]);
  });

  test("shows every call that an aspect intercepts with it, in the sequence and the activity", async ({ page }) => {
    const errors = await open(page, "frames");
    await page.selectOption("#uml-flow-mode", "sequence");
    const box = '#uml g.behaviour:has(> text.behaviour:text-is("sell()"))';
    expect(await flyTo(page, await numberOf(page, "SaleService", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, box + " > g.flow");
    const flow = box + " > g.flow";
    // Plain, which nothing intercepts, stays out.
    await expect.poll(async () => (await texts(page, flow + " > text.flow-ref-text")).join(" ")).toBe(
      "Daily.rate() Fixed.rate() Rounding.round()");
    const rows = async () => (await down(page, flow + " > text")).filter((t) => /Audit|\(\)|SaleService\.total|map/.test(t));
    expect(await rows()).toEqual(["sell()", "alt Rate.rate() [Daily]", "Audit.log", "Daily.rate()", "Fixed.rate()", "Audit.log",
      "Audit.log", "Rounding.round()", "alt Sales.save()", "Audit.log", "no implementation in the map"]);
    expect(await texts(page, flow + " > text.flow-alt-text")).toEqual(["alt Rate.rate() [Daily]", "alt Sales.save()"]);
    expect(await texts(page, flow + " > text.flow-alt-guard")).toEqual(["[Fixed]", "[λ]"]);
    expect(await texts(page, flow + " > text.flow-note-text")).toEqual(["λ", "no implementation in the map"]);
    await expectClean(page, "sequence with what intercepts every call");
    await shot(page, "frames", "sequence");

    await page.selectOption("#uml-flow-mode", "activity");
    await zoomToNode(page, box);
    await expect.poll(() => page.locator(box + " rect.act-node.aspect").count()).toBe(4);
    await expectClean(page, "activity with what intercepts every call");
    await shot(page, "frames", "activity");
    expect(errors).toEqual([]);
  });

  test("shows what intercepts a step within a method, whether it calls something or not", async ({ page }) => {
    const errors = await open(page, "frames");
    await page.selectOption("#uml-flow-mode", "sequence");
    const box = '#uml g.behaviour:has(> text.behaviour:text-is("refund()"))', flow = box + " > g.flow";
    expect(await flyTo(page, await numberOf(page, "SaleService", "component"))).toBe(true);
    await zoomToNode(page, box);
    await zoomToNode(page, flow);
    await expect.poll(async () => (await texts(page, flow + " > text.flow-ref-text")).join(" ")).toBe(
      "Plain.trim() (possible)");
    expect(await texts(page, flow + " > text.flow-note-text")).toEqual(["read SaleService.total"]);
    const rows = async () => (await down(page, flow + " > text")).filter((t) => /Audit|\(\)|SaleService\.total|map/.test(t));
    expect(await rows()).toEqual(["refund()", "Audit.log", "read SaleService.total", "Plain.trim() (possible)"]);
    // The other goes round the call, and may not go on to it.
    expect((await texts(page, flow + " text.act-aspect-text")).join(" ")).toContain("may not proceed");
    await expectClean(page, "sequence with aspects at steps");
    await shot(page, "frames", "steps-sequence");

    await page.selectOption("#uml-flow-mode", "activity");
    await zoomToNode(page, box);
    await expect.poll(() => page.locator(box + " rect.act-node.aspect").count()).toBe(2);
    await expectClean(page, "activity with aspects at steps");
    await shot(page, "frames", "steps-activity");
    expect(errors).toEqual([]);
  });
});

test.describe("plain-java", () => {
  test.skip(!maps.includes("plain-java"), "no plain-java map");

  test("shows the Maven module and profiles of an artifact, and its project as one source", async ({ page }) => {
    const errors = await open(page, "plain-java");
    await expect(page.locator("#sources")).toHaveText("Sources: shop (maven, refreshed, snapshot 000000000000, 2 parts)");
    await expect(page.locator("#sources")).toHaveAttribute("title", /shop\/core \(maven/);
    await page.locator("#uml g.box.kind-component text.name").first().click();
    await expect(page.locator("#uml-panel")).toContainText("app/pom.xml (jar)");
    await expect(page.locator("#uml-panel li").filter({ hasText: "in pom.xml" })).toHaveText([
      "<b>dev</b>: applied; active by default; changes build; in pom.xml",
      "prod: only with -P prod; in pom.xml"
    ]);
    expect(errors).toEqual([]);
  });

  test("opens the activity of a method from its class, without beans", async ({ page }) => {
    const errors = await open(page, "plain-java");
    const act = "#uml g.opened-activity text.act-title";

    await page.fill("#uml-search", "show");
    await page.locator("#uml-results li").filter({ hasText: "show(long)" }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("show(long)");
    await expect(page.locator("#uml-panel .activity-toggle")).toHaveText("Show activity");
    expect(await page.locator(act).count()).toBe(0);

    // The button opens it beside the class's box, with the box in view.
    await page.locator("#uml-panel .activity-toggle").click();
    await settle(page);
    expect(await texts(page, act)).toEqual(["act show(long)"]);
    await expect(page.locator("#uml-panel .activity-toggle")).toHaveText("Hide activity");
    expect(page.url()).toContain("&activity=open");
    await expectClean(page, "activity of show(long)");
    await shot(page, "plain-java", "1-activity");

    // The address opens it again.
    await page.reload();
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await settle(page);
    await expect(page.locator(act)).toHaveText(["act show(long)"]);

    // The button closes it.
    await page.locator("#uml-panel .activity-toggle").click();
    await settle(page);
    expect(await page.locator(act).count()).toBe(0);
    expect(page.url()).not.toContain("activity=open");

    // A method without code in the map offers none.
    await page.fill("#uml-search", "findById");
    await page.locator("#uml-results li").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("findById(long)");
    expect(errors).toEqual([]);
  });
});

test.describe("hostile", () => {
  test.skip(!maps.includes("hostile"), "no hostile map");

  test("shows hostile names as text", async ({ page }) => {
    const errors = await open(page, "hostile");
    await expect(page.locator("#title")).toHaveText("<script>alert(1)</script> & \"co\"");

    const numbers = await loadSearch(page);
    for (const n of numbers) {
      await flyTo(page, n);
      const name = await page.evaluate((n) => SDMAP_UML.searchIndex().of.get(n)[0], n);
      await expect(page.locator("#uml-panel h2")).toHaveText(name);
    }
    await shot(page, "hostile", "2-last");

    // Nothing in the names became markup.
    expect(await page.locator("img, foreignObject, #uml script, .panel script, iframe").count()).toBe(0);
    // Only the page's own scripts: those in assets/, and the map's
    // uml/map.js.
    expect(await page.evaluate(() => document.querySelectorAll("script").length)).toBeLessThanOrEqual(6);
    expect(errors).toEqual([]);
  });
});

test.describe("classes of the same name", () => {
  test.skip(!maps.includes("namesakes"), "no namesakes map");

  test("are told apart in an activity", async ({ page }) => {
    const errors = await open(page, "namesakes");
    expect(await flyTo(page, await numberOf(page, "move()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    await zoomToNode(page, box + " > rect.act-node.kind-action");
    await expectClean(page, "activity of move()");
    const words = joined(await texts(page, box + " > text"));
    expect(words).toContain("com.clinic.store.Stock.take()");
    expect(words).toContain("com.clinic.web.Stock.take()");
    expect(errors).toEqual([]);
  });

  test("are told apart in a sequence, also in its refs", async ({ page }) => {
    const errors = await open(page, "namesakes");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "move()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.flow";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.flow-head-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.flow-ref");
    await expectClean(page, "sequence of move()");
    expect(joined(await texts(page, box + " > text.flow-head-text"))).toBe("CallerOrderscom.clinic.store.Stockcom.clinic.web.Stock");
    expect(joined(await texts(page, box + " > text.flow-ref-text"))).toBe("com.clinic.store.Stock.take()com.clinic.web.Stock.take()");
    await shot(page, "namesakes", "sequence");
    expect(errors).toEqual([]);
  });
});

test.describe("calls through classes that are no beans", () => {
  test.skip(!maps.includes("through"), "no through map");

  test("are in the sequence where they lead on, and the panel counts the others", async ({ page }) => {
    const errors = await open(page, "through");
    const note = page.locator("#uml-panel p", { hasText: "The sequence leaves out" });
    expect(await flyTo(page, await numberOf(page, "place()"))).toBe(true);
    // The activity leaves out nothing.
    await expect(note).toHaveCount(0);
    await page.selectOption("#uml-flow-mode", "sequence");
    await expect(note).toHaveText("The sequence leaves out 2 calls of classes that are no beans and lead to no bean, data, request or message.");
    const box = "#uml g.behaviour:has(> text.selected) > g.flow";
    for (let i = 0; i < 4 && (await page.locator(box + " > text.flow-head-text").count()) === 0; i++) await zoomIn(page, 2);
    await zoomToNode(page, box + " > rect.flow-ref");
    await expectClean(page, "sequence of place()");
    expect(joined(await texts(page, box + " > text.flow-head-text"))).toBe("CallerOrdersChecker");
    expect(joined(await texts(page, box + " > text.flow-ref-text"))).toBe("Checker.check()Checker.count()");
    // A flow too long to draw small says what the frame holds.
    expect((await texts(page, box + " > text.flow-more")).join(" ").replace(/\s+/g, " ")).toBe("… 60 steps");
    // The flow inside goes on to the bean behind the class.
    for (let i = 0; i < 6 && !joined(await texts(page, box + " text.flow-ref-text")).includes("Stock.take()"); i++) await zoomIn(page, 2);
    expect(joined(await texts(page, box + " text.flow-ref-text"))).toContain("Stock.take()");
    await shot(page, "through", "sequence");
    expect(errors).toEqual([]);
  });
});

test.describe("many effects", () => {
  test.skip(!maps.includes("effects"), "no effects map");

  test("are all in the panel once their step is picked, with a filter and links", async ({ page }) => {
    const errors = await open(page, "effects");
    await loadSearch(page);
    expect(await flyTo(page, await numberOf(page, "build()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    await zoomToNode(page, box + " > rect.act-node.kind-action");
    await expectClean(page, "activity of build()");
    const effects = page.locator("#uml-panel section.list", { has: page.locator("h3", { hasText: /^Effects/ }) });
    await expect(effects).toHaveCount(0);
    // As many are drawn as before, then how many more there are.
    const drawn = await page.locator(box + " > text.act-effect-text").count();
    expect(joined(await texts(page, box + " > text.act-effect-tech"))).toContain("+ " + (45 - drawn) + " more");
    // On the step, and on what says how many more there are.
    const places = [];
    for (const l of [page.locator(box + " > rect.act-node.kind-action"), page.locator(box + " > text.act-effect-tech", { hasText: "more" })]) places.push(await l.boundingBox());
    for (const r of places) {
      await page.mouse.click(r.x + r.width / 2, r.y + r.height / 2);
      await settle(page);
      await expect(effects.locator("h3")).toHaveText("Effects (45)");
      await expect(effects.locator("li")).toHaveCount(45);
    }
    await page.fill("#uml-panel input", "topic15");
    await expect(effects.locator("h3")).toHaveText("Effects (1 of 45)");
    await expect(effects.locator("li")).toHaveText("topic15 channel · kafka · goes on · out");
    // What the method that hears it does, each contract once: it tells itself on.
    const behind = page.locator("#uml-panel section.list", { has: page.locator("h3", { hasText: /^Behind contracts/ }) });
    await expect(behind.locator("h3")).toHaveText("Behind contracts (3 of 4)");
    await expect(behind.locator("li").first()).toHaveText(/^\w+ .*asynchronous, behind topic15, in heard\(\)$/);
    // In a thread of its own, behind a method that runs while the sender waits.
    await page.fill("#uml-panel input", "topic13");
    await expect(behind.locator("li")).toHaveText(/^table2 table · sql · deeper · out\s*asynchronous, behind topic13, in told\(\)$/);
    const nobody = page.locator("#uml-panel section.list", { has: page.locator("h3", { hasText: /^Nothing in the map receives/ }) });
    await page.fill("#uml-panel input", "topic14");
    await expect(nobody.locator("li")).toHaveText("topic14 channel · kafka · out");
    await page.fill("#uml-panel input", "topic15");
    await shot(page, "effects", "panel");
    await effects.locator("a.jump").click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("topic15");
    // The contract says so itself.
    await page.fill("#uml-panel input", "");
    await expect(behind.locator("h3")).toHaveText("Behind contracts (3)");
    await expect(behind.locator("li", { hasText: "table1" })).toHaveText(/^table1 table · sql · out\s*asynchronous, in heard\(\)$/);
    expect(errors).toEqual([]);
  });

  test("of a method are in the panel from the frame of its activity", async ({ page }) => {
    const errors = await open(page, "effects");
    expect(await flyTo(page, await numberOf(page, "load()"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    await zoomToNode(page, box + " > rect.act-frame");
    const r = await page.locator(box + " > text.act-effect-tech", { hasText: "more" }).boundingBox();
    await page.mouse.click(r.x + r.width / 2, r.y + r.height / 2);
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("load()");
    await expect(page.locator("#uml-panel section.list h3").first()).toHaveText("Effects (45)");
    expect(errors).toEqual([]);
  });
});

test.describe("gaps", () => {
  test.skip(!maps.includes("gaps"), "no gaps map");

  test("are marked at the box, told in the panel and drawn at the call and in the sequence", async ({ page }) => {
    const errors = await open(page, "gaps");
    const notes = page.locator("#uml-panel section.list", { has: page.locator("h3", { hasText: "Notes of the analysis" }) });
    expect(await flyTo(page, await numberOf(page, "Archive"))).toBe(true);
    await expect(notes.locator("li")).toHaveText("load: line 7: the path is not known");
    await expect(page.locator("#uml g.gaps text", { hasText: "!" }).first()).toBeVisible();
    await shot(page, "gaps", "1-class");

    expect(await flyTo(page, await numberOf(page, "build()"))).toBe(true);
    await expect(notes).toHaveCount(0);
    const box = "#uml g.behaviour:has(> text.selected) > g.activity";
    await zoomToNode(page, box + " > rect.act-node.kind-action");
    await expect(page.locator(box + " > text.act-effect-text.gap")).toHaveText("unresolved file path");
    await expect(page.locator(box + " > text.act-effect-tech.gap")).toHaveText("not known");
    await expectClean(page, "activity of build()");
    await shot(page, "gaps", "2-activity");

    expect(await flyTo(page, await numberOf(page, "load()"))).toBe(true);
    await expect(notes.locator("li")).toHaveText("line 7: the path is not known");
    await page.selectOption("#uml-flow-mode", "sequence");
    await settle(page);
    await expect(page.locator("#uml g.behaviour text", { hasText: "the path is not known" }).first()).toBeVisible();
    await shot(page, "gaps", "3-sequence");
    expect(errors).toEqual([]);
  });
});

test.describe("similar", () => {
  test.skip(!maps.includes("similar"), "no similar map");

  test("shows structures with the same data, proven and estimated, and jumps to them", async ({ page }) => {
    const errors = await open(page, "similar");
    await loadSearch(page);
    expect(await flyTo(page, await numberOf(page, "Customer"))).toBe(true);
    await expect(page.locator("#uml-panel h2")).toHaveText("Customer");
    const proven = page.locator("#uml-panel h3", { hasText: "Same data, proven" });
    await expect(proven).toHaveText("Same data, proven (1)");
    await expect(page.locator("#uml-panel h3", { hasText: "Similar, estimated" })).toHaveText("Similar, estimated (2)");
    // The highest value first, as "~ 0.83", with the field pairs, the selected class's field first.
    await expect(page.locator("#uml-panel ul.similar .estimate")).toHaveText(["~ 0.83", "~ 0.52"]);
    await expect(page.locator("#uml-panel ul.similar .pairs").first()).toHaveText("id = customerId, name = fullName, email");
    await shot(page, "similar", "1-panel");

    await page.locator("#uml-panel ul.similar a.jump", { hasText: "CustomerDto" }).click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("CustomerDto");
    await expect(page.locator("#uml-panel ul.similar .estimate")).toHaveText(["~ 0.83"]);
    await expect(page.locator("#uml-panel ul.similar .pairs")).toHaveText("customerId = id, fullName = name, email");
    await expect(page.locator("#uml-panel h3", { hasText: "Same data, proven" })).toHaveCount(0);
    expect(errors).toEqual([]);
  });

});

test.describe("links of a selected line", () => {
  test.skip(!maps.includes("behaviours"), "no behaviours map");

  test("run beside the texts of its box", async ({ page }) => {
    const errors = await open(page, "behaviours");
    await page.fill("#uml-search", "log()");
    await page.locator("#uml-results li", { hasText: "log()" }).first().click();
    await settle(page);
    // The method calls the one below it: out of its line, down, and into the other.
    await expect(page.locator("#uml line.xref.out")).toHaveCount(3);
    const crossed = await page.evaluate(() => {
      const box = document.querySelector("#uml text.selected").closest("g.box");
      const lines = [...document.querySelectorAll("#uml line.xref")].map((l) => l.getBoundingClientRect());
      return [...box.querySelectorAll("text")].filter((t) => {
        const r = t.getBoundingClientRect();
        return lines.some((l) => l.left < r.right - 1 && l.right > r.left + 1 && l.top < r.bottom - 1 && l.bottom > r.top + 1);
      }).map((t) => t.textContent);
    });
    expect(crossed).toEqual([]);
    await expectClean(page, "line selected");
    expect(errors).toEqual([]);
  });
});

test.describe("large", () => {
  test.skip(!maps.includes("large"), "no large map");

  test("shows the relations of a package selected in the grid", async ({ page }) => {
    const errors = await open(page, "large");

    // The 400 packages form a grid that draws no edges by itself.
    expect(await page.locator("#uml g.inner > path, #uml g.inner > g.edge").count()).toBe(0);

    // Package p10 uses p5 and is used by p20 and p21 (see the fixture).
    await page.fill("#uml-search", "com.example.p10");
    await page.locator("#uml-results li", { hasText: /com\.example\.p10(?!\d)/ }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("com.example.p10");
    await expect(page.locator("#uml line.relation.out")).toHaveCount(1);
    await expect(page.locator("#uml line.relation.in")).toHaveCount(2);
    await expect(page.locator("#uml-panel h3", { hasText: "Uses (1)" })).toHaveCount(1);
    await expect(page.locator("#uml-panel h3", { hasText: "Used by (2)" })).toHaveCount(1);
    // Inside the package com.example, its packages are named relative to it.
    await expect(page.locator("#uml-panel a.jump", { hasText: /^p5$/ })).toHaveCount(1);
    await expectClean(page, "package selected in the grid");
    await shot(page, "large", "2-relations");

    // A jump goes to the package at the other end.
    await page.locator("#uml-panel a.jump", { hasText: /^p5$/ }).click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("com.example.p5");
    await expect(page.locator("#uml line.relation.in")).toHaveCount(2);

    expect(errors).toEqual([]);
  });

  test("hints at the classes of a package before they show", async ({ page }) => {
    const errors = await open(page, "large");

    // Zoom in step by step and note, for each package, the first step at
    // which it shows its classes as ghosts and the first at which it shows
    // its own class diagram (boxes of classes right in its inner diagram,
    // not deeper), and whether any package shows both at once.
    const ghostAt = {}, classesAt = {};
    let both = 0;
    for (let i = 0; i < 12; i++) {
      await page.evaluate(() => {
        const c = SDMAP_UML.stats().camera;
        const r = document.getElementById("uml-stage").getBoundingClientRect();
        const k = c.k * 1.5;
        SDMAP_UML.zoomTo(c.x + r.width / 2 / c.k - r.width / 2 / k, c.y + r.height / 2 / c.k - r.height / 2 / k, k);
      });
      await settle(page);
      const step = await page.evaluate(() => {
        const out = { ghosts: [], classes: [], both: 0 };
        document.querySelectorAll("#uml g.kind-package").forEach((g) => {
          const ghost = [...g.children].some((c) => c.matches("g.ghost"));
          const classes = [...g.children].some((c) => c.matches("g.inner") && [...c.children].some((x) => x.matches("g.kind-class, g.outlines.kind-class")));
          if (ghost) out.ghosts.push(g.dataset.h);
          if (classes) out.classes.push(g.dataset.h);
          if (ghost && classes) out.both++;
        });
        return out;
      });
      step.ghosts.forEach((h) => { if (!(h in ghostAt)) ghostAt[h] = i; });
      step.classes.forEach((h) => { if (!(h in classesAt)) classesAt[h] = i; });
      both += step.both;
    }
    // A package that showed its classes showed their ghosts before, at most
    // two steps of 1.5 before, the span of the ghosts (see LOD.T.ghost);
    // two for a package seen from the start.
    const gaps = Object.keys(classesAt).filter((h) => h in ghostAt).map((h) => classesAt[h] - ghostAt[h]);
    expect(Object.keys(classesAt).length, "packages that showed their classes").toBeGreaterThan(0);
    expect(gaps.length, "of them with ghosts before").toBe(Object.keys(classesAt).length);
    expect(gaps.every((g) => g >= 1 && g <= 2), "steps between ghosts and classes: " + gaps.join(",")).toBe(true);
    expect(gaps, "a package with ghosts two steps before").toContain(2);
    expect(both, "packages with both").toBe(0);
    await expectClean(page, "ghosts of classes");
    expect(errors).toEqual([]);
  });

  test("selects a box drawn as an outline", async ({ page }) => {
    const errors = await open(page, "large");

    // Zoom in until the packages or the classes of some package show as
    // outlines.
    const outlines = page.locator("#uml g.kind-package g.outlines > path.frame");
    for (let i = 0; i < 12 && (await outlines.count()) === 0; i++) {
      await page.evaluate(() => {
        const c = SDMAP_UML.stats().camera;
        const r = document.getElementById("uml-stage").getBoundingClientRect();
        const k = c.k * 1.5;
        SDMAP_UML.zoomTo(c.x + r.width / 2 / c.k - r.width / 2 / k, c.y + r.height / 2 / c.k - r.height / 2 / k, k);
      });
      await settle(page);
    }
    expect(await outlines.count(), "packages with outlined classes").toBeGreaterThan(0);

    // The middle of an outlined box on screen (outlines also lie in the
    // margin drawn around the screen).
    const point = await page.evaluate(() => {
      const stage = document.getElementById("uml-stage").getBoundingClientRect();
      for (const path of document.querySelectorAll("#uml g.kind-package g.outlines > path.frame")) {
        const re = /M([-\d.e]+),([-\d.e]+)h([-\d.e]+)v([-\d.e]+)/g;
        let m;
        while ((m = re.exec(path.getAttribute("d")))) {
          const p = path.ownerSVGElement.createSVGPoint();
          p.x = Number(m[1]) + Number(m[3]) / 2;
          p.y = Number(m[2]) + Number(m[4]) / 2;
          const s = p.matrixTransform(path.getScreenCTM());
          if (s.x > stage.left + 10 && s.x < stage.right - 10 && s.y > stage.top + 10 && s.y < stage.bottom - 10) return { x: s.x, y: s.y };
        }
      }
      return null;
    });
    expect(point, "an outlined box on screen").not.toBeNull();
    await page.mouse.click(point.x, point.y);
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText(/^(Class\d+|com\.example\.p\d+)$/);
    await expect(page.locator("#uml g.outlines > rect.frame.selected")).toHaveCount(1);
    expect(errors).toEqual([]);
  });

  test("keeps the elements of the picture between redraws", async ({ page }) => {
    const errors = await open(page, "large");

    // Zoom in until classes show, so that boxes, text and outlines are drawn.
    for (let i = 0; i < 8; i++) {
      await page.evaluate(() => {
        const c = SDMAP_UML.stats().camera;
        const r = document.getElementById("uml-stage").getBoundingClientRect();
        const k = c.k * 1.5;
        SDMAP_UML.zoomTo(c.x + r.width / 2 / c.k - r.width / 2 / k, c.y + r.height / 2 / c.k - r.height / 2 / k, k);
      });
      await settle(page);
    }

    // The SVG under the camera, each element with its attributes sorted, so
    // that a kept element and a new one with the same attributes compare
    // equal.
    const picture = () => page.evaluate(() => {
      const write = (n) => n.nodeType === 3 ? n.data : "<" + n.tagName + [...n.attributes].map((a) => " " + a.name + "=" + JSON.stringify(a.value)).sort().join("") + ">" + [...n.childNodes].map(write).join("") + "</" + n.tagName + ">";
      return write(document.querySelector("#uml g.camera"));
    });

    // A redraw of the same camera keeps every element.
    const before = await page.evaluate(() => {
      window.__marked = [...document.querySelectorAll("#uml g.camera *")];
      window.__marked.forEach((n) => { n.__mark = true; });
      const c = SDMAP_UML.stats().camera;
      SDMAP_UML.zoomTo(c.x, c.y, c.k);
      return window.__marked.length;
    });
    expect(before, "elements drawn").toBeGreaterThan(50);
    const kept = await page.evaluate(() => [...document.querySelectorAll("#uml g.camera *")].filter((n) => n.__mark).length);
    expect(kept).toBe(before);

    // Panning a little keeps most of them.
    await page.evaluate(() => {
      const c = SDMAP_UML.stats().camera;
      SDMAP_UML.zoomTo(c.x + 40 / c.k, c.y + 30 / c.k, c.k);
    });
    await settle(page);
    const afterPan = await page.evaluate(() => [...document.querySelectorAll("#uml g.camera *")].filter((n) => n.__mark).length);
    expect(afterPan / before, "share of elements kept by a small pan").toBeGreaterThan(0.8);

    // Zooming in and out again, and panning back, gives exactly the picture
    // that a redraw from nothing gives.
    for (const f of [2, 2, 0.5, 0.5]) {
      await page.evaluate((f) => {
        const c = SDMAP_UML.stats().camera;
        const r = document.getElementById("uml-stage").getBoundingClientRect();
        const k = c.k * f;
        SDMAP_UML.zoomTo(c.x + r.width / 2 / c.k - r.width / 2 / k, c.y + r.height / 2 / c.k - r.height / 2 / k, k);
      }, f);
      await settle(page);
    }
    await page.evaluate(() => {
      const c = SDMAP_UML.stats().camera;
      SDMAP_UML.zoomTo(c.x - 40 / c.k, c.y - 30 / c.k, c.k);
    });
    await settle(page);
    const reused = await picture();
    await page.evaluate(() => {
      const camera = document.querySelector("#uml g.camera");
      while (camera.firstChild) camera.removeChild(camera.firstChild);
      const c = SDMAP_UML.stats().camera;
      SDMAP_UML.zoomTo(c.x, c.y, c.k);
    });
    const fresh = await picture();
    expect(reused.length).toBeGreaterThan(2000);
    expect(reused === fresh, "the kept picture equals a fresh one").toBe(true);
    await expectClean(page, "after reuse");
    expect(errors).toEqual([]);
  });

  test("keeps only a bounded part of a huge map", async ({ page }) => {
    const errors = await open(page, "large");
    const nodes = () => page.evaluate(() => document.querySelectorAll("#uml *").length);

    // The start shows the outer boxes and the diagrams right inside them,
    // a handful out of 402.
    expect(await page.evaluate(() => SDMAP_UML.stats().diagrams)).toBeLessThanOrEqual(3);
    expect(await nodes()).toBeLessThan(MAX_SVG_NODES);

    // Zoomed in on the grid of packages, only the diagrams of packages that
    // are drawn large enough to show their classes load; there are far too
    // many packages near to fetch any ahead. The camera jumps to where twelve
    // wheel steps at (520, 470) would take it, and four times further, as
    // the packages lie inside com.example: with real wheel events, how
    // many diagrams the frames on the way load depends on timing.
    await page.evaluate(() => {
      const r = document.getElementById("uml-stage").getBoundingClientRect();
      const sx = 520 - r.left, sy = 470 - r.top;
      const c = SDMAP_UML.stats().camera;
      const k = c.k * Math.pow(Math.exp(120 * 0.0015), 12) * 4;
      const wx = c.x + sx / c.k, wy = c.y + sy / c.k;
      SDMAP_UML.zoomTo(wx - sx / k, wy - sy / k, k);
    });
    await settle(page);
    const grid = await page.evaluate(() => ({
      stats: SDMAP_UML.stats(),
      shown: document.querySelectorAll("#uml g.kind-package > g.inner").length
    }));
    expect(grid.shown, "packages showing their classes").toBeGreaterThan(0);
    // Besides those, at most a few that are about to show are fetched ahead
    // (PREFETCH_MAX_NEAR in uml.js).
    expect(grid.stats.diagrams, "diagrams over the grid of packages").toBeLessThanOrEqual(grid.shown + 12);
    await shot(page, "large", "0-grid");

    const numbers = await loadSearch(page);

    // Fitted to the package diagram, the packages show; their classes are
    // still too small to make out and stay hidden.
    const code = await page.evaluate(() => {
      const ix = SDMAP_UML.searchIndex();
      const n = ix.entries.findIndex((e) => e[1] === "namespace");
      // The component, Code and com.example, which holds the packages.
      return ix.paths[ix.entries[n][3]].slice(0, 3);
    });
    await page.evaluate((path) => new Promise((done) => SDMAP_UML.flyTo(path, null, done)), code);
    await settle(page);
    expect(await page.evaluate(() => SDMAP_UML.stats().boxes), "boxes shown in the package diagram").toBeGreaterThan(100);
    expect(await page.locator("#uml g.kind-package g.kind-package g.kind-package > g.inner").count(), "packages showing their classes").toBe(0);
    await expectClean(page, "package diagram");
    await shot(page, "large", "0-packages");

    let most = { diagrams: 0, loading: 0, boxes: 0, edges: 0, nodes: 0 };
    let i = 0;
    for (const n of sample(150, numbers)) {
      // Wait for each flight to land but not for its diagrams to load: the
      // reader keeps searching.
      await page.evaluate((n) => new Promise((done) => { const p = SDMAP_UML.place(n); SDMAP_UML.flyTo(p[0], p[1], done); }), n);
      const s = await page.evaluate(() => SDMAP_UML.stats());
      most = {
        diagrams: Math.max(most.diagrams, s.diagrams),
        loading: Math.max(most.loading, s.loading),
        boxes: Math.max(most.boxes, s.boxes),
        edges: Math.max(most.edges, s.edges),
        nodes: Math.max(most.nodes, await nodes())
      };
      if (i++ % 30 === 0) {
        await settle(page);
        await expectClean(page, "large, element " + n);
        await shot(page, "large", "1-element-" + n);
      }
    }
    await settle(page);
    console.log("large map, most at once: " + JSON.stringify(most));

    // Panning a little moves what is drawn already instead of redrawing it.
    const frame = () => page.evaluate(() => SDMAP_UML.stats().frame);
    const box = await page.locator("#uml").boundingBox();
    const x = box.x + box.width / 2, y = box.y + box.height / 2;
    const first = await frame();
    await page.mouse.move(x, y);
    await page.mouse.down();
    for (let i = 1; i <= 20; i++) await page.mouse.move(x + i * 5, y + i * 3);
    const during = await frame();
    await page.mouse.up();
    expect(during - first, "redraws while panning").toBeLessThanOrEqual(1);

    expect(most.diagrams).toBeLessThanOrEqual(MAX_DIAGRAMS);
    expect(most.loading).toBeLessThanOrEqual(MAX_LOADING);
    expect(most.boxes).toBeLessThanOrEqual(MAX_BOXES);
    expect(most.edges).toBeLessThanOrEqual(MAX_EDGES);
    expect(most.nodes).toBeLessThanOrEqual(MAX_SVG_NODES);
    expect(errors).toEqual([]);
  });
});

test("a graph's data model joins nodes and relationships with the classes stored so", async ({ page }) => {
  test.skip(!maps.includes("graph"), "no graph map");
  const errors = await open(page, "graph");
  const node = '#uml g.box.kind-table:has(> g.text > text.name:text-is("Movie"))';
  const model = node + " > g.table-model";
  await zoomToNode(page, "#uml g.box.kind-component");
  for (let i = 0; i < 8 && (await page.locator(node).count()) === 0; i++) await zoomIn(page, 1.4);
  await zoomToNode(page, node);
  for (let i = 0; i < 12 && (await page.locator(model + " text.struct-member").count()) === 0; i++) await zoomIn(page, 1.4);
  expect((await texts(page, model + " text.struct-stereotype")).sort()).toEqual(["«entity»", "«entity»", "«node»", "«node»", "«relationship»"]);
  // The person's end of the relationship is a line, the movie's an arrow.
  await expect(page.locator(model + " polyline.struct-edge.both")).toHaveCount(1);
  await expect(page.locator(model + " polyline.struct-edge.maps")).toHaveCount(3);
  // A property and the field stored in it are highlighted together.
  await page.locator(model + " text.struct-member", { hasText: /^tagline/ }).click();
  await expect.poll(async () => (await texts(page, model + " text.struct-member.chained")).sort()).toEqual(["-description: String", "tagline: String"]);
  // The panel lists the properties, and the relationships as links.
  const list = (title) => page.locator(`#uml-panel h3:text-is("${title}") + ul > li`);
  await page.locator(node + " > g.text > text.name").first().click();
  await expect(list("Properties (3)")).toHaveText(["released: String", "tagline: String", "title: String"]);
  await expect(list("Relationships (1)")).toHaveText(["ACTED_IN ← Person"]);
  await list("Relationships (1)").locator("a.jump").first().click();
  await settle(page);
  await expect(list("Joins (1)")).toHaveText(["Person → Movie"]);
  expect(errors).toEqual([]);
});

test.describe("shop data model", () => {
  test.skip(!maps.includes("shop"), "no shop map");

  const table = '#uml g.box.kind-table:has(> g.text > text.name:text-is("product"))';
  // The members of the data models shown: zoomed in, the product's.
  const members = "#uml g.table-model text.struct-member";
  const member = (page, text) => page.locator(members).filter({ hasText: new RegExp("^" + text.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&") + "$") }).first();
  // The members highlighted, sorted, once the redraw after a click is done.
  const chained = async (page) => (await texts(page, members + ".chained")).sort();
  // Only the members near the screen are drawn: zooms out until these are.
  async function zoomOutTo(page, wanted) {
    for (let i = 0; i < 8; i++) {
      const there = await chained(page);
      if (wanted.every((w) => there.includes(w))) return;
      await zoomIn(page, 0.8);
    }
  }

  // Zooms to the database's port, wherever the layout has it, out until the
  // tables on its card show, and to the product's.
  async function zoomToTable(page) {
    await zoomToNode(page, "#uml g.port.required:has(text:text-matches(\"^Database\"))");
    for (let i = 0; i < 8 && (await page.locator(table).count()) === 0; i++) await zoomIn(page, 1 / 1.4);
    await zoomToNode(page, table);
  }

  // Zooms into the product table, in the card of the database, until its
  // data model shows.
  async function openProduct(page) {
    const errors = await open(page, "shop");
    await zoomToTable(page);
    for (let i = 0; i < 6 && (await page.locator(table + " > g.table-model").count()) === 0; i++) await zoomIn(page, 1.4);
    // The classes of the product's data model show by name first, their
    // members once they read.
    const model = table + " > g.table-model";
    for (let i = 0; i < 6 && (await page.locator(model + " text.struct-member").count()) === 0; i++) await zoomIn(page, 1.4);
    await expect(page.locator(model + " text.struct-member").first()).toBeAttached();
    return errors;
  }

  // Clicks a member of the data model, zoomed so that it reads.
  async function clickMember(page, text) {
    const r = await member(page, text).boundingBox();
    await page.evaluate((r) => {
      const stage = document.getElementById("uml-stage").getBoundingClientRect();
      const c = SDMAP_UML.stats().camera;
      const k = c.k * stage.width / 4 / r.width;
      const x = c.x + (r.x + r.width / 2 - stage.left) / c.k, y = c.y + (r.y + r.height / 2 - stage.top) / c.k;
      SDMAP_UML.zoomTo(x - stage.width / 2 / k, y - stage.height / 2 / k, k);
    }, r);
    await settle(page);
    const b = await member(page, text).boundingBox();
    await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    await settle(page);
  }

  test("shows the classes of a data model by name first, then their members and the maps lines", async ({ page }) => {
    const errors = await open(page, "shop");
    await zoomToTable(page);
    await zoomIn(page, 0.85);
    const model = table + " > g.table-model";
    for (let i = 0; i < 6 && (await page.locator(model).count()) === 0; i++) await zoomIn(page, 1.4);
    // Wide enough to show its classes, too small for their members: names
    // alone, and no maps lines yet.
    expect(await texts(page, model + " text.struct-name")).toContain("Product");
    await expect(page.locator(model + " text.struct-member")).toHaveCount(0);
    await expect(page.locator(model + " polyline.struct-edge.maps")).toHaveCount(0);
    for (let i = 0; i < 6 && (await page.locator(model + " text.struct-member").count()) === 0; i++) await zoomIn(page, 1.4);
    await expect(page.locator(model + " text.struct-member").first()).toBeAttached();
    expect(await page.locator(model + " polyline.struct-edge.maps").count()).toBeGreaterThan(0);
    expect(errors).toEqual([]);
  });

  test("counts the tables and the classes of the data model of a table that code uses", async ({ page }) => {
    const errors = await open(page, "shop");
    expect(await flyTo(page, await numberOf(page, "withOrders()"))).toBe(true);
    const badges = "#uml text.struct-badge";
    // The method reads both at one call, so each is at its frame and at that call.
    for (let i = 0; i < 10 && (await page.locator(badges, { hasText: "2 tables" }).count()) < 2; i++) await zoomIn(page, 1.1);
    expect((await texts(page, badges)).sort()).toEqual(
      ["◇ 1 table, 2 classes", "◇ 1 table, 2 classes", "◇ 2 tables, 1 class", "◇ 2 tables, 1 class"]);
    // The text stays in the body of the shape.
    const inside = await page.locator(badges).evaluateAll((ts) => ts.map((t) => {
      const r = t.getBoundingClientRect(), y = (r.top + r.bottom) / 2;
      return [...document.querySelectorAll("#uml rect.struct-body")].map((b) => b.getBoundingClientRect())
        .some((b) => b.top < y && y < b.bottom && b.left <= r.left && r.right <= b.right);
    }));
    expect(inside).toEqual([true, true, true, true]);
    expect(errors).toEqual([]);
  });

  test("says of each read of a table whether it is direct, via joins, or both", async ({ page }) => {
    const errors = await open(page, "shop");
    await page.fill("#uml-search", "tag");
    await page.locator("#uml-results li").filter({ hasText: /^tag\b.*dataset/ }).first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("tag");
    const reads = await texts(page, "#uml-panel ul.consumed li");
    // relatedTags() names the tag table and joins it again through the
    // products; tagsWithImages() names it only.
    const related = reads.filter((t) => t.includes("relatedTags("));
    expect(related.length).toBeGreaterThan(0);
    related.forEach((t) => expect(t).toContain("reads direct and via Tag.products.tags"));
    const images = reads.filter((t) => t.includes("tagsWithImages("));
    expect(images.length).toBeGreaterThan(0);
    images.forEach((t) => expect(t).toMatch(/reads direct(?! and)/));
    expect(errors).toEqual([]);
  });

  test("highlights a column, the field that maps to it and what is derived from it", async ({ page }) => {
    const errors = await openProduct(page);
    await clickMember(page, "price_amount: BigDecimal");
    const price = ["-amount: BigDecimal", "/priceAmount: BigDecimal", "price_amount: BigDecimal"];
    await zoomOutTo(page, price);
    await expect.poll(() => chained(page)).toEqual(price);
    await expect(page.locator("#uml g.table-model rect.struct-chain")).toHaveCount(3);
    expect((await page.evaluate(() => SDMAP_UML.chain())).length).toBe(3);
    await shot(page, "shop", "data-model-chain");
    // A computed property highlights every field it is computed from, and
    // what stands for them, but not what the fields have in common.
    await clickMember(page, "/label: String");
    const parts = ["/label: String", "name: String", "-name: String", "currency: String", "-currency: String"];
    await zoomOutTo(page, parts);
    await expect.poll(() => chained(page)).toEqual(expect.arrayContaining(parts));
    const label = await chained(page);
    expect(label).not.toContain("price_amount: BigDecimal");
    await expectClean(page, "the product's data model");
    // A click elsewhere ends the highlight.
    await page.mouse.click(5, 300);
    await settle(page);
    await expect.poll(() => chained(page)).toEqual([]);
    expect(await page.evaluate(() => SDMAP_UML.chain())).toBe(null);
    expect(errors).toEqual([]);
  });
});

test.describe("otp-release", () => {
  test.skip(!maps.includes("otp-release"), "no otp-release map");

  test("shows the fields of a struct by their names", async ({ page }) => {
    const errors = await open(page, "otp-release");
    await page.fill("#uml-search", "Greeter.Point");
    await page.locator("#uml-results li").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("Point");
    await expect(page.locator("#uml-panel dt").first()).toHaveText("documentation");
    await expect(page.locator("#uml-panel dd").first()).toHaveText("A point.");
    await expect(page.locator("#uml-panel dt").nth(1)).toHaveText("fields");
    await expect(page.locator("#uml-panel dd").nth(1)).toHaveText("x, y");
    expect(errors).toEqual([]);
  });

  test("shows the fields of a JSON schema with their types", async ({ page }) => {
    const errors = await open(page, "otp-release");
    await page.fill("#uml-search", "Greeting");
    await page.locator("#uml-results li").first().click();
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("Greeting");
    await expect(page.locator("#uml-panel dt").first()).toHaveText("json_schema");
    await expect(page.locator("#uml-panel dd").first()).toHaveText(
      'fields: version: "1.0", name: string, tone: tone, lines: line; file: priv/schemas/greeting.schema.json; kind: object');
    expect(errors).toEqual([]);
  });
});

test.describe("across-shop", () => {
  test.skip(!maps.includes("across-shop"), "no across-shop map");

  // A long title is cut; its tooltip holds the whole of it.
  const act = (title) => "g.activity:has(> text.act-title:has-text(\"act " + title + "\"))";

  test("zooms from a call that leaves the map into what offers it in other maps", async ({ page }) => {
    const errors = await open(page, "across-shop");
    expect(await flyTo(page, await numberOf(page, "Checkout", "component"))).toBe(true);
    await zoomUntil(page, "#uml g.behaviour:has(> text.behaviour:text-is(\"checkout()\"))", act("checkout()"), 4);
    const steps = "#uml-deep g.act-steps";
    await zoomUntil(page, act("checkout()") + " > .act-node", steps + " > rect.kind-step", 8);
    // The request may reach either stock map, the message reaches both.
    // Long lines wrap, so the parts are joined as one.
    const said = (await texts(page, steps + " text.act-text")).join(" ").replace(/\. /g, ".");
    expect(said).toContain("→ one of: across-stock-a: StockApi.handle() | across-stock-b: StoreApi.handle()");
    expect(said).toContain("→ each of: across-ship: Dispatch.handle() | across-stock-b: StoreApi.handle()");
    await shot(page, "across-shop", "steps");

    // Zoomed in, each step shows the activities of the other maps side by
    // side.
    const ship = act("across-ship: Dispatch.handle()"), stock = act("across-stock-a: StockApi.handle()");
    const storeB = act("across-stock-b: StoreApi.handle()");
    for (const [step, other] of [["Events.paid()", ship], ["Stock.item()", stock]]) {
      await zoomToNode(page, steps + " text.act-text:text-matches(\"^" + step.replace(/[.()]/g, "\\\\$&") + "\")");
      await expect(page.locator(other)).toHaveCount(1);
      await expect(page.locator(storeB)).not.toHaveCount(0);
    }
    await zoomToNode(page, stock + " > rect.act-frame");
    await shot(page, "across-shop", "stock-a");
    await expectClean(page, "activity of another map");
    // Once the activity fills the screen, the title names the maps that
    // the flow went through.
    await zoomIn(page, 3);
    await expect(page.locator("#title")).toHaveText("across-shop › checkout() › across-stock-a › StockApi.handle()");

    // A click on its step selects the code of the other map, with a link
    // to its page. The layer lets events through to the map; the page
    // finds what is under a click itself.
    // On its edge, away from what it opens inside.
    const fb = await page.locator(stock + " > rect.act-node").first().boundingBox();
    await page.mouse.click(fb.x + fb.width - 8, fb.y + fb.height / 2);
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("check()");
    await expect(page.locator("#uml-panel .type")).toContainText("map across-stock-a");
    expect(await page.locator("#uml-panel a.other-map").getAttribute("href")).toMatch(/^\.\.\/across-stock-a\/uml\/\.\.\/index\.html#number=[0-9]+$/);
    expect(errors).toEqual([]);

    // The link opens that map at the element.
    await page.locator("#uml-panel a.other-map").click();
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await settle(page);
    await expect(page.locator("#title")).toHaveText("across-stock-a");
    await expect(page.locator("#uml-panel h2")).toHaveText("check()");
    expect(errors).toEqual([]);
  });

  // Nothing comes back to who sends a message: an open arrow without a
  // reply. Which of its listeners gets it, and when, is not known.
  test("sends a message to its listeners without a reply", async ({ page }) => {
    const errors = await open(page, "across-shop");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "Journal", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onJournal()\"))";
    await zoomUntil(page, box, box + " text.flow-alt-text", 4);
    expect((await texts(page, box + " text.flow-alt-text")).join(" | ")).toContain("par one or each of, order not fixed");
    const sent = page.locator(box + " > g.flow > line.flow-request");
    expect(await sent.evaluateAll((all) => all.map((e) => e.getAttribute("marker-end")))).toEqual(["url(#m-flow-open)", "url(#m-flow-open)"]);
    await expect(page.locator(box + " > g.flow > line.flow-reply")).toHaveCount(0);
    await shot(page, "across-shop", "message");
    await expectClean(page, "a message to two listeners");
    expect(errors).toEqual([]);
  });

  // All the listeners of an event run: no choice of one of them. The one with a thread of its
  // own gives nothing back.
  for (const mode of ["sequence", "activity"]) {
    test("shows that all listeners of an event run, in the " + mode, async ({ page }) => {
      const errors = await open(page, "across-shop");
      await page.selectOption("#uml-flow-mode", mode);
      expect(await flyTo(page, await numberOf(page, "Counter", "component"))).toBe(true);
      const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onCounter()\"))";
      const sequence = mode === "sequence";
      await zoomUntil(page, box, box + (sequence ? " text.flow-request-text" : " text.act-text"), 6);
      expect((await texts(page, box + " text")).join(" ")).toContain("listeners in any order");
      if (sequence) {
        await expect(page.locator(box + " > g.flow > line.flow-request")).toHaveCount(3);
        await expect(page.locator(box + " > g.flow > line.flow-reply")).toHaveCount(2);
        await expect(page.locator(box + " text.flow-alt-text")).toHaveCount(0);
      } else {
        await expect(page.locator(box + " .act-decision")).toHaveCount(0);
        await expect(page.locator(box + " .act-bar")).toHaveCount(2);
      }
      await shot(page, "across-shop", "listeners-" + mode);
      await expectClean(page, "all listeners of an event");
      expect(errors).toEqual([]);
    });
  }

  // A listener that waits for the commit runs behind what the sender does after it sent.
  test("shows a listener that waits for the commit behind the sender's steps", async ({ page }) => {
    const errors = await open(page, "across-shop");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "Till", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onTill()\"))";
    await zoomUntil(page, box, box + " text.flow-request-text", 6);
    const at = (what) => page.locator(box + " > g.flow > " + what).evaluateAll((all) => all.map((e) => e.getBoundingClientRect().top));
    const [does, heard] = [await at("rect.flow-prepare"), await at("line.flow-request")];
    // It sends, then writes.
    expect(does).toHaveLength(2);
    expect(heard).toHaveLength(1);
    expect(Math.max(...does)).toBeLessThan(heard[0]);
    expect((await texts(page, box + " > g.flow > text")).join(" | ")).toMatch(/Sold.*data access|Sold.*update/);
    await shot(page, "across-shop", "commit");
    await expectClean(page, "a listener behind the commit");
    expect(errors).toEqual([]);
  });

  // It waits for the transaction of the method that called the sender, too: it stands there,
  // and where the event is sent, a note says so.
  for (const mode of ["sequence", "activity"]) {
    test("shows a listener at the end of the transaction that another method begins, in the " + mode, async ({ page }) => {
      const errors = await open(page, "across-shop");
      await page.selectOption("#uml-flow-mode", mode);
      expect(await flyTo(page, await numberOf(page, "Desk", "component"))).toBe(true);
      const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onDesk()\"))";
      const step = mode === "sequence" ? " text.flow-ref-text" : " text.act-text";
      await zoomUntil(page, box, box + step, 6);
      const top = (what) => page.locator(box + step).filter({ hasText: what }).first().evaluate((e) => e.getBoundingClientRect().top);
      expect(await top("onTill")).toBeLessThan(await top("onReceipts"));
      await shot(page, "across-shop", "commit-deeper-" + mode);
      await expectClean(page, "a listener behind another method");
      expect(errors).toEqual([]);
    });
  }

  // One that the sender tells of again and again runs for each time.
  test("shows a listener that waits for the commit for each event that was sent", async ({ page }) => {
    const errors = await open(page, "across-shop");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "Refunds", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onRefunds()\"))";
    await zoomUntil(page, box, box + " text.flow-request-text", 6);
    const frames = (await texts(page, box + " > g.flow > text.flow-alt-text")).join(" | ");
    expect(frames).toMatch(/loop.*while more\(\).*loop.*for each .*Sold sent/);
    await shot(page, "across-shop", "commit-loop");
    await expectClean(page, "a listener for each event");
    expect(errors).toEqual([]);
  });

  // What a method does itself and what the framework sends behind it are steps of its
  // sequence and of its activity.
  for (const mode of ["sequence", "activity"]) {
    test("shows what a method writes, and what is sent if it fails, in the " + mode, async ({ page }) => {
      const errors = await open(page, "across-shop");
      await page.selectOption("#uml-flow-mode", mode);
      expect(await flyTo(page, await numberOf(page, "Archive", "component"))).toBe(true);
      const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"onArchive()\"))";
      const step = mode === "sequence" ? " text.flow-prepare-text" : " text.act-text";
      await zoomUntil(page, box, box + step, 4);
      const all = async () => (await texts(page, box + " text")).join(" ").replace(/\. /g, ".");
      for (let i = 0; i < 6 && !(await all()).includes("archive"); i++) await zoomIn(page, 2);
      const said = await all();
      for (const t of ["JdbcTemplate.update()", "archive", "if it fails", "across-ship: Dispatch.handle()", "across-stock-b: StoreApi.handle()"]) {
        expect(said).toContain(t);
      }
      await shot(page, "across-shop", "own-" + mode);
      await expectClean(page, "what a method writes and what follows it, " + mode);
      expect(errors).toEqual([]);
    });
  }

  // The sequence goes on as the activity does: a request that either stock
  // map may answer is an alt with a ref into each, a message that the ship
  // and a stock map both get a par whose order is not fixed; zoomed in, a
  // ref draws the flow of the other map from that map's files.
  test("follows a sequence into the flows of other maps", async ({ page }) => {
    const errors = await open(page, "across-shop");
    await page.selectOption("#uml-flow-mode", "sequence");
    expect(await flyTo(page, await numberOf(page, "Checkout", "component"))).toBe(true);
    const box = "#uml g.behaviour:has(> text.behaviour:text-is(\"checkout()\"))";
    await zoomUntil(page, box, box + " text.flow-alt-text", 4);
    const said = async (s) => (await texts(page, box + " " + s)).join(" | ");
    for (let i = 0; i < 6 && !(await said("text.flow-alt-text")).includes("one of"); i++) await zoomIn(page, 2);
    expect(await said("text.flow-alt-text")).toContain("alt http GET /items/{id} → one of");
    expect(await said("text.flow-alt-text")).toContain("par each of, order not fixed [map across-ship]");
    expect(await said("text.flow-alt-guard")).toContain("[map across-stock-a] | [map across-stock-b]");
    const refs = await said("text.flow-ref-text");
    // Firefox in CI twice showed "ref" as the name of a frame, which no run
    // here repeats: should it fail, the message says what each frame drew.
    const names = ["across-stock-a: StockApi.handle()", "across-stock-b: StoreApi.handle()", "across-ship: Dispatch.handle()"];
    const drawn = names.every((r) => refs.includes(r)) ? "" : await refsDrawn(page, errors);
    for (const r of names) expect(refs, drawn).toContain(r);
    expect(await said("text.flow-head-text")).toContain("map across-stock-a");
    await shot(page, "across-shop", "sequence");
    await expectClean(page, "sequence across maps");

    // Zoomed into the ref, the other map's flow stands inside it, right of
    // its name.
    const into = box + " g.flow g.flow g.flow text.flow-head-text";
    const inside = () => page.evaluate(() => {
      const t = [...document.querySelectorAll("#uml text.flow-ref-text")].find((e) => e.textContent === "across-stock-a: StockApi.handle()");
      let r = t;
      while (r && !(r.tagName === "rect" && r.classList.contains("flow-ref"))) r = r.previousElementSibling;
      const b = r.getBoundingClientRect(), stage = document.getElementById("uml-stage").getBoundingClientRect();
      const c = SDMAP_UML.stats().camera, w = b.width / 3 / c.k, h = b.height / c.k;
      const x = c.x + (b.right - stage.left) / c.k - w, y = c.y + (b.top - stage.top) / c.k;
      const k = Math.min(stage.width / w, stage.height / h) * 0.9;
      SDMAP_UML.zoomTo(x + w / 2 - stage.width / 2 / k, y + h / 2 - stage.height / 2 / k, k);
    });
    for (let i = 0; i < 4 && (await page.locator(into).count()) === 0; i++) { await inside(); await settle(page); }
    expect(await texts(page, into)).toContain("StockApi");
    await shot(page, "across-shop", "sequence-stock-a");
    await expectClean(page, "sequence of another map");

    // Once that flow fills the screen, the camera is in it, as in a node of
    // an activity, and the title names the way there.
    for (let i = 0; i < 4 && !(await page.locator("#title").textContent()).includes("›"); i++) await zoomIn(page, 2);
    await expect(page.locator("#title")).toHaveText("across-shop › item() › across-stock-a › StockApi.handle()");
    expect(page.url()).toMatch(/[#&]in=/);
    await shot(page, "across-shop", "sequence-room");

    // The flow in the room shows its lifelines, as on the map.
    const lifelines = await page.evaluate(() =>
      [...document.querySelectorAll("#uml-deep line.lifeline")].map((l) => getComputedStyle(l).stroke));
    expect(lifelines.length).toBeGreaterThan(0);
    expect(lifelines.filter((s) => s === "none")).toEqual([]);
    const link = page.url();

    // A click on the call of the store's method selects that method of the
    // other map, with a link to its page.
    const at = await page.evaluate(() => {
      const s = document.getElementById("uml-stage").getBoundingClientRect();
      const t = [...document.querySelectorAll("#uml-deep text.flow-text")].find((e) => {
        const r = e.getBoundingClientRect();
        return e.textContent === "load()" && r.left > s.left && r.right < s.right && r.top > s.top && r.bottom < s.bottom;
      });
      const r = t.getBoundingClientRect();
      return [r.x + r.width / 2, r.y + r.height / 2];
    });
    await page.mouse.click(at[0], at[1]);
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("load()");
    await expect(page.locator("#uml-panel .type")).toContainText("map across-stock-a");
    expect(await page.locator("#uml-panel a.other-map").getAttribute("href")).toMatch(/^\.\.\/across-stock-a\/uml\/\.\.\/index\.html#number=[0-9]+$/);
    // A click on nothing drawn picks the method whose flow fills the screen.
    const st = await page.locator("#uml-stage").boundingBox();
    await page.mouse.click(st.x + st.width - 20, st.y + st.height - 20);
    await settle(page);
    await expect(page.locator("#uml-panel .type")).toContainText("map across-stock-a");

    // The link of the room leads there again.
    await page.goto("about:blank");
    await page.goto(link);
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await expect(page.locator("#title")).toHaveText("across-shop › item() › across-stock-a › StockApi.handle()", { timeout: 20000 });
    expect(errors).toEqual([]);
  });

  test("names, at a contract, where it goes on in other maps and where it comes from", async ({ page }) => {
    const errors = await open(page, "across-stock-a");
    const n = await numberOf(page, "GET /items/{id}", "operation");
    expect(n).toBeGreaterThanOrEqual(0);
    await page.goto(page.url().split("#")[0] + "#number=" + n);
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await settle(page);
    await expect(page.locator("#uml-panel h2")).toHaveText("GET /items/{id}");
    await expect(page.locator("#uml-panel h3", { hasText: "Comes from other maps" })).toHaveCount(1);
    const from = page.locator("#uml-panel li a.other-map");
    await expect(from).toHaveText("map across-shop: GET /items/{id}");
    expect(await from.getAttribute("href")).toMatch(/^\.\.\/across-shop\/uml\/\.\.\/index\.html#number=[0-9]+$/);
    await shot(page, "across-stock-a", "comes-from");

    // The link opens the shop at its request, which says where it goes on.
    await from.click();
    await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
    await settle(page);
    await expect(page.locator("#title")).toHaveText("across-shop");
    await expect(page.locator("#uml-panel h2")).toHaveText("GET /items/{id}");
    await expect(page.locator("#uml-panel h3", { hasText: "Goes on in other maps" })).toHaveCount(1);
    await expect(page.locator("#uml-panel li", { hasText: "map across-stock-b: StoreApi.handle()" })).toHaveCount(1);
    await shot(page, "across-shop", "goes-on");
    expect(errors).toEqual([]);
  });
});
