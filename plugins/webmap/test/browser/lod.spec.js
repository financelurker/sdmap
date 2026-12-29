// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// What the UML view draws at each level of detail, held in a golden file.
// For some test maps, the camera stops at Fit and at a series of zoom
// levels over some components, and at each stop the test writes down a
// signature of what is drawn: how many elements of each tag and class
// there are in the map and in the layer of inner activities, which arrow
// heads they carry, and how many texts with which content. Positions are
// left out, so the signature says which details show at a zoom level,
// not where they lie to the last digit.
//
// Every change of what shows at which zoom changes the golden files
// (golden/lod/<map>.json): a change that should not alter the picture must
// leave it as it is. Run with SDMAP_UPDATE_GOLDEN=1 to write it anew, and
// look at its diff.

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { test, expect } = require("@playwright/test");

const mapsDir = process.env.SDMAP_BROWSER_MAPS;
if (!mapsDir) throw new Error("set SDMAP_BROWSER_MAPS to the directory of the built maps");

// The maps, the elements to stop over (the first ones of each type in
// the search index, by name, in a flow mode or the default one) and the
// zoom levels over each, as factors of the zoom that a search hit flies to.
// SDMAP_LOD_MAPS and SDMAP_LOD_GOLDEN pick other maps and another folder for
// their files, for trying a change on maps outside the test set.
const MAPS = process.env.SDMAP_LOD_MAPS ? process.env.SDMAP_LOD_MAPS.split(",") : ["behaviours", "contracts", "messages", "sample-app"];
const STOPS = [["component", 3, null], ["function", 3, null], ["function", 3, "sequence"]];
const ZOOMS = [0.25, 0.5, 1, 2, 4, 8, 16, 32, 64];
const goldenDir = process.env.SDMAP_LOD_GOLDEN || path.join(__dirname, "golden", "lod");

async function settle(page) {
  await page.waitForFunction(() => {
    const s = SDMAP_UML.stats();
    return !s.flying && s.loading === 0 && !s.activities && !s.redraw;
  }, null, { timeout: 60000 });
}

// The signature of what is drawn now.
function signature() {
  const counts = {};
  const texts = [];
  const add = (key) => { counts[key] = (counts[key] || 0) + 1; };
  [["map", document.getElementById("uml")], ["deep", document.getElementById("uml-deep")]].forEach(([layer, root]) => {
    if (!root) return;
    root.querySelectorAll("*").forEach((node) => {
      // The lines of a rect's border (D.border) are part of the rect.
      if (node.closest("defs") || node.closest(".overlay") || node.classList.contains("side")) return;
      const cls = (node.getAttribute("class") || "").split(/\s+/).filter(Boolean).sort().join(".");
      add(layer + " " + node.tagName + (cls ? "." + cls : ""));
      ["marker-start", "marker-end"].forEach((m) => { if (node.getAttribute(m)) add(layer + " " + m + " " + node.getAttribute(m)); });
      if (node.tagName === "text" || node.tagName === "tspan" || node.tagName === "title") {
        if (node.firstChild && node.firstChild.nodeType === 3) texts.push(layer + " " + node.tagName + " " + node.firstChild.nodeValue);
      }
    });
  });
  const sorted = {};
  Object.keys(counts).sort().forEach((k) => { sorted[k] = counts[k]; });
  return { counts: sorted, texts: texts.sort() };
}

test.describe("levels of detail", () => {
  test.skip(({ browserName }) => browserName !== "chromium", "the golden file is written in Chromium");

  const present = MAPS.filter((name) => fs.existsSync(path.join(mapsDir, name, "index.html")));

  for (const name of present) {
    test(name + " shows the same details at each zoom level", async ({ page }) => {
      await page.goto("file://" + path.join(path.resolve(mapsDir), name, "index.html"));
      await page.waitForFunction(() => window.SDMAP_UML && SDMAP_UML.stats().frame > 0);
      await settle(page);
      const stops = {};
      const record = async (stop) => {
        const s = await page.evaluate(signature);
        const hash = crypto.createHash("sha256").update(s.texts.join("\n")).digest("hex").slice(0, 16);
        stops[stop] = { counts: s.counts, texts: s.texts.length, text_hash: hash };
      };
      await record("fit");
      await page.evaluate(() => SDMAP_UML.loadSearch());
      await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
      const picks = [];
      for (const [type, count, mode] of STOPS) {
        const some = await page.evaluate(([type, count]) => {
          const { entries: e, numbers } = SDMAP_UML.searchIndex();
          return e.map((x, i) => [x[0], i]).filter((x) => e[x[1]][1] === type)
            .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] - b[1])).slice(0, count).map(([label, i]) => [label, numbers[i]]);
        }, [type, count]);
        some.forEach(([label, n]) => picks.push([type + " " + label + (mode ? " (" + mode + ")" : ""), n, mode]));
      }
      for (const [stop, n, mode] of picks) {
        await page.evaluate((m) => SDMAP_UML.flowMode(m || "activity"), mode);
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
          await record(stop + " x" + z);
        }
      }
      const file = path.join(goldenDir, name + ".json");
      if (process.env.SDMAP_UPDATE_GOLDEN) {
        fs.mkdirSync(goldenDir, { recursive: true });
        // One line per stop, so that a diff names the stops that changed.
        const lines = Object.keys(stops).map((k) => " " + JSON.stringify(k) + ": " + JSON.stringify(stops[k]));
        fs.writeFileSync(file, "{\n" + lines.join(",\n") + "\n}\n");
      }
      expect(stops).toEqual(JSON.parse(fs.readFileSync(file, "utf8")));
    });
  }
});
