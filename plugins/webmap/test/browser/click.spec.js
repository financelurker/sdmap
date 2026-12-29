// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Everything the UML view draws can be clicked. For each test map, the
// camera stops at Fit and at a series of zoom levels over the first
// component and the first method, and at each stop the test clicks a few
// shapes of each kind that are drawn, each at a point where that shape is
// the topmost one, and checks what the click selects:
//
// - every click selects something, so the panel shows its details;
// - a click on a line between two boxes, its label, its arrow head or the
//   ports at its ends selects that line, not the box it is drawn in;
// - a click on a line between a behaviour and a contract selects an
//   element (the contract), not the bean it is drawn in;
// - what a click selects is marked on the screen.

const fs = require("fs");
const path = require("path");
const { test, expect } = require("@playwright/test");

const mapsDir = process.env.SDMAP_BROWSER_MAPS;
if (!mapsDir) throw new Error("set SDMAP_BROWSER_MAPS to the directory of the built maps");

const MAPS = ["behaviours", "contracts", "messages", "sample-app", "similar", "long-names", "hostile", "large"];
const STOPS = ["component", "function"];
const ZOOMS = [0.25, 1, 4, 16];
// Shapes clicked per kind (tag and class) at one stop.
const PER_KIND = 2;

async function settle(page) {
  await page.waitForFunction(() => {
    const s = SDMAP_UML.stats();
    return !s.flying && s.loading === 0 && !s.activities && !s.redraw;
  }, null, { timeout: 60000 });
}

// The shapes drawn now, each with a point where it is the topmost shape,
// and what a click on it must select: "edge", "element" or "any".
function shapes(perKind) {
  const svg = document.getElementById("uml"), deep = document.getElementById("uml-deep");
  const stage = svg.closest("#uml-stage").getBoundingClientRect();
  const tools = document.getElementById("uml-tools").getBoundingClientRect();
  const moving = svg.classList.contains("moving");
  svg.classList.remove("moving");
  deep.classList.add("hit");
  const topmost = (x, y) => document.elementsFromPoint(x, y).find((e) => e instanceof SVGElement && e.tagName !== "svg" && e.tagName !== "g");
  const inside = (x, y, r) => x > r.left && x < r.right && y > r.top && y < r.bottom;
  const seen = {}, out = [];
  document.querySelectorAll("[data-click]").forEach((e) => e.removeAttribute("data-click"));
  for (const shape of document.querySelectorAll("#uml rect, #uml path, #uml line, #uml circle, #uml polyline, #uml text, #uml-deep rect, #uml-deep path, #uml-deep line, #uml-deep circle, #uml-deep polyline, #uml-deep text")) {
    // The dot that switches a behaviour between activity and sequence
    // diagram switches, it selects nothing.
    if (shape.closest("defs, .overlay, .tiny-label, .flow-switch")) continue;
    const cls = (shape.getAttribute("class") || "").split(/\s+/).filter((c) => c && c !== "selected" && c !== "faint").sort().join(".");
    const kind = shape.tagName + "." + cls + (shape.closest(".port.inner") ? " in-line-port" : "");
    if ((seen[kind] || 0) >= perKind) continue;
    const r = shape.getBoundingClientRect();
    if (r.width + r.height < 4) continue;
    const points = [];
    if (shape.getTotalLength && /^(path|line|polyline)$/.test(shape.tagName) && getComputedStyle(shape).fill === "none") {
      const len = shape.getTotalLength(), m = shape.getScreenCTM();
      [0.5, 0.3, 0.7].forEach((f) => { const q = shape.getPointAtLength(len * f); points.push([m.a * q.x + m.c * q.y + m.e, m.b * q.x + m.d * q.y + m.f]); });
    } else {
      [[0.5, 0.5], [0.3, 0.5], [0.7, 0.5], [0.5, 0.3]].forEach(([fx, fy]) => points.push([r.left + r.width * fx, r.top + r.height * fy]));
    }
    const at = points.find(([x, y]) => inside(x, y, stage) && !inside(x, y, tools) && topmost(x, y) === shape);
    if (!at) continue;
    seen[kind] = (seen[kind] || 0) + 1;
    shape.setAttribute("data-click", out.length);
    const onLine = /(^|\.)(edge|edge-hit|line-head)(\.|$)/.test(cls) ||
      (shape.tagName === "text" && /label/.test(cls) && shape.parentNode.getAttribute("class") === "inner") ||
      !!shape.closest(".port.inner:not(.ports .port)");
    const toContract = /(^|\.)region-link(\.|$)/.test(cls) && !/(^|\.)(bus|group)(\.|$)/.test(cls);
    out.push({ kind, x: at[0], y: at[1], n: out.length, expect: onLine ? "edge" : toContract ? "element" : "any" });
  }
  deep.classList.remove("hit");
  if (moving) svg.classList.add("moving");
  return out;
}

// How many shapes drawn on the screen are marked as selected.
function marked() {
  const stage = document.getElementById("uml-stage").getBoundingClientRect();
  return [...document.querySelectorAll("#uml .selected, #uml-deep .selected")].filter((e) => {
    const r = e.getBoundingClientRect(), cs = getComputedStyle(e);
    return r.width + r.height > 0 && cs.visibility !== "hidden" && cs.display !== "none" &&
      r.right > stage.left && r.left < stage.right && r.bottom > stage.top && r.top < stage.bottom;
  }).length;
}

// Whether the shape is still the topmost one at its point.
function still(c) {
  const svg = document.getElementById("uml"), deep = document.getElementById("uml-deep");
  const moving = svg.classList.contains("moving");
  svg.classList.remove("moving");
  deep.classList.add("hit");
  const top = document.elementsFromPoint(c.x, c.y).find((e) => e instanceof SVGElement && e.tagName !== "svg" && e.tagName !== "g");
  deep.classList.remove("hit");
  if (moving) svg.classList.add("moving");
  return !!top && top.getAttribute("data-click") === String(c.n);
}

test.describe("clicks", () => {
  test.skip(({ browserName }) => browserName !== "chromium", "hit testing is checked in Chromium");

  const present = MAPS.filter((name) => fs.existsSync(path.join(mapsDir, name, "index.html")));

  for (const name of present) {
    test(name + ": every drawn shape selects something, a line itself, and marks it", async ({ page }) => {
      const errors = [];
      page.on("pageerror", (e) => errors.push(String(e)));
      await page.goto("file://" + path.join(path.resolve(mapsDir), name, "index.html"));
      await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
      await settle(page);
      const wrong = [];
      let clicked = 0;
      const check = async (stop) => {
        for (const c of await page.evaluate(shapes, PER_KIND)) {
          if (!(await page.evaluate(still, c))) continue;
          await page.mouse.click(c.x, c.y);
          const s = await page.evaluate(() => SDMAP_UML.selection());
          clicked++;
          const ok = s && (c.expect === "any" || (c.expect === "edge" ? !!s.edge : !s.edge && s.element !== null));
          if (!ok) wrong.push(stop + ": " + c.kind + " selects " + JSON.stringify(s));
          // What a click selects is marked where it was clicked.
          await settle(page);
          if (s && !(await page.evaluate(marked))) wrong.push(stop + ": " + c.kind + " marks nothing");
          await page.keyboard.press("Escape");
        }
      };
      await check("fit");
      await page.evaluate(() => SDMAP_UML.loadSearch());
      await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
      for (const type of STOPS) {
        const n = await page.evaluate((type) => {
          const { entries: e, numbers } = SDMAP_UML.searchIndex();
          const some = e.map((x, i) => [x[0], i]).filter((x) => e[x[1]][1] === type)
            .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] - b[1]));
          return some.length ? numbers[some[0][1]] : null;
        }, type);
        if (n === null) continue;
        await page.evaluate((n) => new Promise((done) => { const p = SDMAP_UML.place(n); SDMAP_UML.flyTo(p[0], p[1], done); }), n);
        await settle(page);
        const base = await page.evaluate(() => SDMAP_UML.stats().camera);
        for (const z of ZOOMS) {
          await page.evaluate(([c, z]) => {
            const r = document.getElementById("uml-stage").getBoundingClientRect();
            const k = c.k * z, cx = c.x + r.width / 2 / c.k, cy = c.y + r.height / 2 / c.k;
            SDMAP_UML.zoomTo(cx - r.width / 2 / k, cy - r.height / 2 / k, k);
          }, [base, z]);
          await settle(page);
          await check(type + " x" + z);
        }
      }
      expect(errors).toEqual([]);
      expect(clicked).toBeGreaterThan(5);
      expect(wrong).toEqual([]);
    });
  }
});
