// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

import fallback, { find as search, "a b" as odd } from "./owners.js";
import * as all from "./all.js";
import data from "./data.json" with { type: "json" };
import "./polyfills.js";
export { search, odd as default };
export * from "./pets.js";
export * as visits from "./visits.js";

var first = 1, second;
let { a, b: [c, , ...others], ["d" + 1]: e = 2, ...rest } = first;
const using = 3;
await using file = open();

export function* ids(start = 0, { end } = {}, ...more) {
  while (start < end) yield start++;
  yield* more;
  yield;
}

export default class extends all.Base {
  static #count = 0;
  static { this.#count = 1; }
  name;
  static async = true;
  get;
  get owner() { return this.#own; }
  set owner(value) { this.#own = value; }
  constructor() { super(); super.start(); }
  async *pages([x]) { for await (const page of x) yield await page; }
  "quoted name"() { return #count in this; }
  [all.key]() {}
}

outer: for (var i = 0, n = 10; i < n; i++) {
  if (i % 2) continue outer;
  else if (i > 5) break outer;
  else { debugger; }
}
for (;;) break;
for (const key in rest) delete rest[key];
for (let of of others) void of;
for (var k = ("x" in rest); k; ) k = null
do i-- ; while (i > 0) first = i
switch (typeof first) {
  case "number":
  case `text`: first += 1; break;
  default: throw new TypeError(`no ${first} or ${`nested ${second}`}`);
}
try { risky(); } catch { recover(); } finally { close(); }
try { risky(); } catch ({ message }) { log(message); }

const add = (x, y = 1) => x + y, later = async id => { await load(id); };
const handler = async function named() { return new.target; };
const object = {
  add, later: add, "x-y": 1, 2: two, [first]: 3, ...rest,
  get size() { return 0; }, set size(v) {}, async *stream() {}, run() {},
};
({ a, b = 2, c: [d] } = object);
const lazy = import("./lazy.js"), here = import.meta.url;
first ??= second?.owner?.["pets"]?.(1, ...others) ?? (first, second);
second = a ** b ** c - d * 2 >>> 1 & ~3 | !x === +y && z || -w;
second = a ? (b) : (c) => d;
second = a < b > (c);
const ratio = total / 2 / count, pattern = /[/]+\/x/giu, tagged = String.raw`\u ${a} b`;
let text = "tab\t \x41 \u{1F600} \
next", numbers = [0x1F, 0b1, 0o7, 1_000n, .5e-3, , 1.];
const élan = new Date, chained = new all.Base.Inner(1)(2)
++i
{ let inner = i } ;
if (a) b
else c
