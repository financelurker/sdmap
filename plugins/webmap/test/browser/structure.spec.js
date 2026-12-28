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
require("../../priv/app/uml-list.js");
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
  now.forEach((c) => labelsFree(c.layout));
});

test("puts a structure together from its numbers and the classes", () => {
  const { whole } = window.SDMAP_STRUCTURES;
  // B has a super class and a field; 9 is not in the first diagram.
  const classes = { 7: ["entity", "A", ["-b: B", "-c: C"], 70, [[8, 0, "b 1"], [9, 1, "c 0..*"]]], 8: [null, "B", [], null, [[7]]] };
  const root = ["parameters", "m", ["a: A", "b: B"], 5, [[7, 0, "a 1"], [8, 1, "b 1"]]];
  expect(whole(["m", 1, [root, 7, 8]], classes)).toEqual({
    title: "m", more: 1, hidden: 0,
    boxes: [
      ["parameters", "m", ["a: A", "b: B"], [0, 1], 5, [[0, 70]]],
      ["entity", "A", ["-b: B", "-c: C"], [0], 70, []],
      [null, "B", [], [], null, []]
    ],
    edges: [[0, 1, "association", 0, "a 1"], [0, 2, "association", 1, "b 1"], [1, 2, "association", 0, "b 1"], [2, 1, "generalization", null, null]]
  });
  // A data model names its lines.
  const model = { edges: [[0, 1, "association", 0, "x ", 1]], sides: [1, 0], maps: [[1, 0]], chains: [[[0, 0], [1, 0]]] };
  expect(whole(["t", 0, [8, 7], model], classes)).toEqual({
    title: "t", more: 0, hidden: 0, tables: 0, ...model,
    boxes: [[null, "B", [], [0], null, [[0, 70]]], ["entity", "A", ["-b: B", "-c: C"], [], 70, []]]
  });
});

test("classes of the same name in one diagram are told apart by their package", () => {
  const { whole } = window.SDMAP_STRUCTURES;
  const classes = { 1: [null, "Tax", [], 1, [], "a.Tax"], 2: [null, "Tax", [], 2, [], "b.Tax"] };
  const names = (...boxes) => whole(["m", 0, boxes], classes).boxes.map((b) => b[1]);
  const root = [null, "Fee", ["-x: Tax", "-y: Tax"], 3, [[1, 0, "x"], [2, 1, "y"]]];
  expect(names(root, 1, 2)).toEqual(["Fee", "a.Tax", "b.Tax"]);
  expect(names(root, 1)).toEqual(["Fee", "Tax"]);
});

test("finds the classes of a structure and where one is used as the build does", () => {
  const { found, users } = window.SDMAP_STRUCTURES;
  const g = JSON.parse(fs.readFileSync(path.join(__dirname, "golden", "found.json"), "utf8"));
  const boxes = g.diagrams.map((d) => found(d, g.refs, g.max));
  expect(boxes.map((d) => d[2].slice(1).map((n) => g.names[n]))).toEqual(g.boxes);
  expect(boxes.map((d) => [d[0], d[1], d[2][0]])).toEqual(g.diagrams.map((d) => [d[0], 0, d[1]]));
  const of = users(g.refs, g.used), shown = {};
  Object.keys(g.names).forEach((n) => { shown[n] = of(+n).map((u) => u[1]); });
  const label = Object.fromEntries(g.used.map((u) => [u[1].split("(")[0], u[1]]));
  expect(shown).toEqual(Object.fromEntries(Object.entries(g.shown_in).map(([n, ms]) => [n, ms.map((m) => label[m])])));
  // At most `max` boxes: the others that these refer to are counted once.
  expect(found(["r", 1], [[], [2, 3], [4, 5], [5, 1], [6], []], 3)).toEqual(["r", 2, [1, 2, 3]]);
});

test("the nearest classes of a structure are its first ones, and say how many it leaves out", () => {
  const { whole } = window.SDMAP_STRUCTURES;
  const classes = {}, n = 100;
  for (let i = 1; i <= n; i++) classes[i] = [null, "C" + i, ["-a: X"], i, i < n ? [[i + 1, 0, "a 1"]] : []];
  const all = Array.from({ length: n }, (_, i) => i + 1);
  const near = whole(["C1", 0, all], classes, 60);
  expect([near.boxes.length, near.edges.length, near.hidden]).toEqual([60, 59, 40]);
  // The last one refers to a class that is left out.
  expect(near.boxes[59].slice(3)).toEqual([[], 60, []]);
  expect(whole(["C1", 0, all], classes).hidden).toBe(0);
  // In a data model, the table stays, and what is derived from a shown class.
  const own = (name) => ["projection", name, [], null, []];
  const model = {
    edges: [[1, 2, "association", 0, "a 1"], [1, 3, "association", null, "«derive»"], [2, 4, "association", null, "«derive»"]],
    sides: [1, 0], maps: [[1, 0], [2, 0]], chains: [[[0, 0], [1, 0], [2, 0]], [[0, 0], [2, 0]]]
  };
  const d = whole(["t", 0, [1, 2, 3, own("P"), own("Q")], model], classes, 1);
  expect(d.boxes.map((b) => b[1])).toEqual(["C1", "C2", "P"]);
  expect([d.hidden, d.tables, d.edges, d.maps, d.chains]).toEqual([2, 0, [[1, 2, "association", null, "«derive»"]], [[1, 0]], [[[0, 0], [1, 0]]]]);
  // The nearest tables are the first ones: here three of 33 are left out.
  const many = { edges: [[0, 32, "association", null, "x"]], sides: [33, 0], maps: [[33, 0], [33, 32]] };
  const t = whole(["t", 0, [...all.slice(0, 34)], many], classes, 60);
  expect([t.boxes.length, t.hidden, t.tables, t.sides, t.edges, t.maps]).toEqual([31, 3, 3, [30, 0], [], [[30, 0]]]);
});

// No label lies on a box or on another label. The page draws a label with
// 0.62 of the font size (20), so a character is 0.62 of 13 wide.
function labelsFree(l) {
  const texts = l.edges.filter((e) => e[2]).map(([, , [text, x, y]]) => ({ text, x, y: y - 9, w: Array.from(text).length * 13 * 0.62, h: 10 }));
  const placed = l.boxes.map(([x, y, w, h, , name]) => ({ text: name, x, y, w, h })), covered = [];
  for (const a of texts) {
    for (const b of placed) if (a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h) covered.push([a.text, b.text]);
    placed.push(a);
    expect(a.x >= 0 && a.y >= 0 && a.x + a.w <= l.size[0] && a.y + a.h <= l.size[1]).toBe(true);
  }
  expect(covered).toEqual([]);
}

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
  labelsFree(l);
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

test("the label of a line from a class to itself has room beside the next class", () => {
  const d = structure(3, [[0, 1], [0, 2], [1, 1]]);
  d.edges.find((e) => e[0] === e[1])[4] = "commonJoinColumnsFilter 0..*";
  drawnWell(d);
});

test("the labels of many lines to one class lie apart", () => {
  const refs = [];
  for (let c = 1; c < 25; c++) refs.push([0, c], [c, 0], [c, 0]);
  const d = structure(25, refs);
  d.edges.forEach((e) => { e[4] = "aFieldWithALongName 0..*"; });
  drawnWell(d);
});

test("the maps labels of a data model lie apart", () => {
  const box = (name) => [null, name, ["id: int"], [], null, []], n = 6;
  const names = (kind) => Array.from({ length: n }, (_, i) => box(kind + i));
  const star = (from) => Array.from({ length: n - 1 }, (_, i) => [from, from + i + 1, "association", 0, "id 1"]);
  // Every class maps to the first two tables.
  const maps = [];
  for (let c = n; c < 2 * n; c++) maps.push([c, 0], [c, 1]);
  labelsFree(layout({ title: "t0", more: 0, boxes: [...names("t"), ...names("C")], edges: [...star(0), ...star(n)], sides: [n, 0], maps }));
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
