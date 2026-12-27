// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// The layout of class diagrams and data models (uml-structure.js): what it
// gives for the structures in golden/structures.json, rules that hold for
// any structure, a bound on its work, and that the page does it in a thread
// of its own. Run with SDMAP_UPDATE_GOLDEN=1 to write the golden file anew,
// and look at its diff.

const fs = require("fs");
const path = require("path");
const { test, expect } = require("@playwright/test");

const golden = path.join(__dirname, "golden", "structures.json");
const mapsDir = process.env.SDMAP_BROWSER_MAPS;

global.window = {};
require("../../priv/app/uml-structure.js");
const layout = window.SDMAP_STRUCTURES.layouts();

// The layout needs no page: once is enough.
test.beforeEach(({ browserName }, info) => {
  test.skip(browserName !== "chromium" && !info.title.startsWith("in a page"), "does not depend on the browser");
});

test("lays out the structures of the golden file as before", () => {
  const cases = JSON.parse(fs.readFileSync(golden, "utf8"));
  const now = cases.map((c) => ({ structure: c.structure, layout: layout(c.structure) }));
  if (process.env.SDMAP_UPDATE_GOLDEN === "1") {
    const lines = (l) => l.map((x) => "      " + JSON.stringify(x)).join(",\n");
    const text = (o) => Object.keys(o).map((k) => `    ${JSON.stringify(k)}: ` +
      (["boxes", "edges"].includes(k) ? `[\n${lines(o[k])}\n    ]` : JSON.stringify(o[k]))).join(",\n");
    fs.writeFileSync(golden, "[\n" + now.map((c) => `  { "structure": {\n${text(c.structure)}\n  }, "layout": {\n${text(c.layout)}\n  } }`).join(",\n") + "\n]\n");
  }
  expect(now).toEqual(JSON.parse(fs.readFileSync(golden, "utf8")));
});

// A structure of `n` classes with a field for each [from, to].
function structure(n, refs) {
  const members = Array.from({ length: n }, () => ["-x: int"]), edges = [];
  for (const [from, to] of refs) {
    if (from >= n || to >= n) continue;
    edges.push([from, to, "association", members[from].length, `f${edges.length} 1`]);
    members[from].push(`-f${edges.length}: C${to}`);
  }
  // Only what the root reaches is in a structure.
  const order = [0];
  for (const a of order) for (const e of edges) if (e[0] === a && !order.includes(e[1])) order.push(e[1]);
  return {
    title: "C0", more: 0,
    boxes: order.map((c) => [null, "C" + c, members[c], [], null, []]),
    edges: edges.filter((e) => order.includes(e[0])).map((e) => [order.indexOf(e[0]), order.indexOf(e[1]), ...e.slice(2)])
  };
}

// Pseudo-random numbers, the same in each run.
function random(seed) {
  return (max) => {
    seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff;
    return (seed >> 8) % max;
  };
}

function drawnWell(d) {
  const l = layout(d), boxes = l.boxes.map(([x, y, w, h]) => ({ x, y, w, h }));
  const inside = (b, [x1, y1], [x2, y2]) => Math.min(x1, x2) < b.x + b.w && Math.max(x1, x2) > b.x && Math.min(y1, y2) < b.y + b.h && Math.max(y1, y2) > b.y;
  const border = (b, [x, y]) => x >= b.x && x <= b.x + b.w && y >= b.y && y <= b.y + b.h && (x === b.x || x === b.x + b.w || y === b.y || y === b.y + b.h);
  expect(l.boxes.filter((b) => b[7])).toHaveLength(1);
  boxes.forEach((a, i) => boxes.slice(i + 1).forEach((b) => {
    expect(a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h).toBe(false);
  }));
  for (const [, flat] of l.edges) {
    const points = [];
    for (let i = 0; i < flat.length; i += 2) points.push([flat[i], flat[i + 1]]);
    expect(boxes.some((b) => border(b, points[0]))).toBe(true);
    expect(boxes.some((b) => border(b, points[points.length - 1]))).toBe(true);
    points.slice(1).forEach((q, i) => {
      const p = points[i];
      expect(p[0] === q[0] || p[1] === q[1]).toBe(true);
      expect(boxes.some((b) => inside(b, p, q))).toBe(false);
    });
  }
}

test("any structure: boxes apart, lines orthogonal from border to border and around the boxes", () => {
  for (let seed = 1; seed <= 100; seed++) {
    const next = random(seed), n = 1 + next(12);
    drawnWell(structure(n, Array.from({ length: next(25) }, () => [next(12), next(12)])));
  }
});

test("a line stays orthogonal where a part of it shrinks to nothing", () => {
  const from = [4, 8, 7, 10, 6, 7, 6, 10, 1, 0, 8, 10, 8, 8, 1], to = [6, 10, 8, 4, 5, 9, 1, 6, 4, 6, 9, 1, 0, 5, 7];
  drawnWell(structure(11, from.map((f, i) => [f, to[i]])));
});

test("a class with two fields of its own type is laid out", () => {
  drawnWell(structure(10, [[0, 9], [9, 4], [4, 4], [3, 9], [0, 3], [4, 4], [4, 0]]));
});

// A diagram may take 20 ms at most. Times vary from machine to machine, so
// the test counts the steps of the searches, which take most of it.
test("the work for the largest structures is bounded", () => {
  const next = random(7), refs = [];
  for (let c = 1; c < 60; c++) refs.push([next(c), c]);
  while (refs.length < 300) refs.push([next(60), next(60)]);
  const before = layout.steps();
  layout(structure(60, refs));
  expect(layout.steps() - before).toBeLessThan(120000);
});

test("in a page opened from its folder, a thread of its own lays out", async ({ page }) => {
  // Any map does: each has the same script.
  const [map] = fs.readdirSync(mapsDir).filter((n) => fs.existsSync(path.join(mapsDir, n, "index.html")));
  await page.goto("file://" + path.join(mapsDir, map, "index.html"));
  const cases = JSON.parse(fs.readFileSync(golden, "utf8"));
  const laid = await page.evaluate((list) => new Promise((done) => {
    let late = false;
    window.SDMAP_STRUCTURES.lay(list, (l) => done({ threaded: window.SDMAP_STRUCTURES.threaded(), late, l }));
    late = true;
  }), cases.map((c) => c.structure));
  expect(laid).toEqual({ threaded: true, late: true, l: cases.map((c) => c.layout) });
});
