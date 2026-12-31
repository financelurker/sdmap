// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// The lists of the panel (uml-list.js): the filter, the groups, and that the
// page holds only what is seen of a long list.

const fs = require("fs");
const path = require("path");
const { test, expect } = require("@playwright/test");

const app = path.join(__dirname, "..", "..", "priv", "app");
const mapsDir = process.env.SDMAP_BROWSER_MAPS;
const texts = (page, selector) => page.locator(selector).allTextContents();

// A panel as in index.html, with a list of `n` methods m0(), m1() … in
// classes of `per` methods, and a list of two properties.
async function panel(page, n, per) {
  await page.setContent('<aside id="uml-panel" class="panel" style="height:600px;width:340px"><div class="filter" hidden><input id="uml-filter"></div><div id="uml-panel-body"></div></aside>');
  await page.addStyleTag({ path: path.join(app, "map.css") });
  await page.addScriptTag({ path: path.join(app, "uml-list.js") });
  await page.evaluate(([n, per]) => {
    const body = document.getElementById("uml-panel-body");
    const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), body);
    const items = Array.from({ length: n }, (_, i) => ["m" + i + "()", "shop.C" + Math.floor(i / per)]);
    const html = (it) => "<b>" + it[0] + "</b>";
    window.show = (about) => lists.show(about, () => about === null ? "<p>nothing</p>" : "<h2>" + about + "</h2>" +
      lists.list({ title: "Used in", items, text: (it) => it.join(" "), html, groups: [(it) => it[1]] }) +
      lists.list({ title: "Properties", items: [["id"], ["name"]], text: (it) => it[0], html }));
    window.show("A");
  }, [n, per]);
}

test("a short list stands open, and the filter searches it all the same", async ({ page }) => {
  await panel(page, 50, 10);
  expect(await texts(page, "h3")).toEqual(["Used in (50)", "Properties (2)"]);
  await expect(page.locator("section").first().locator("ul > li")).toHaveCount(50);
  await expect(page.locator("details")).toHaveCount(0);
  await page.fill("#uml-filter", "c4 M4");
  expect(await texts(page, "h3")).toEqual(["Used in (10 of 50)"]);
  await page.fill("#uml-filter", "");
  expect(await texts(page, "h3")).toEqual(["Used in (50)", "Properties (2)"]);
});

test("a long list is folded into groups, which the filter looks into", async ({ page }) => {
  await panel(page, 120, 60);
  expect(await texts(page, "summary")).toEqual(["C0 60", "C1 60"]);
  await expect(page.locator("details li")).toHaveCount(0);
  await page.locator("summary").first().click();
  await expect(page.locator("details li")).toHaveCount(60);
  // The panel is made anew while its files arrive: what is unfolded stays,
  // until something else is selected.
  await page.evaluate(() => show("A"));
  await expect(page.locator("details li")).toHaveCount(60);
  await page.fill("#uml-filter", "m11");
  expect(await texts(page, "h3")).toEqual(["Used in (11 of 120)"]);
  await expect(page.locator("section").first().locator("ul > li")).toHaveCount(11);
  await page.evaluate(() => show("B"));
  await expect(page.locator("#uml-filter")).toHaveValue("");
  await expect(page.locator("details li")).toHaveCount(0);
  await page.evaluate(() => show(null));
  await expect(page.locator(".filter")).toBeHidden();
});

test("what more there is to say of an entry is folded in a long list only", async ({ page }) => {
  await panel(page, 120, 60);
  await page.evaluate(() => {
    const items = Array.from({ length: 51 }, (_, i) => "GET /" + i);
    const list = { title: "Read by", items, text: (it) => it, html: (it) => it, more: (it) => "<p>calls of " + it + "</p>" };
    const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), document.getElementById("uml-panel-body"));
    lists.show("B", () => lists.list(list));
  });
  await expect(page.locator("li > details")).toHaveCount(51);
  await expect(page.locator("li p")).toHaveCount(0);
  await page.locator("summary").nth(7).click();
  await expect(page.locator("li p")).toHaveText(["calls of GET /7"]);
  await page.fill("#uml-filter", "/50");
  expect(await texts(page, "li")).toEqual(["GET /50calls of GET /50"]);
});

test("the items below an item stand under it, and the filter finds them", async ({ page }) => {
  await panel(page, 1, 1);
  await page.evaluate(() => {
    const body = document.getElementById("uml-panel-body");
    const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), body);
    const all = (it) => [it[0]].concat(it[1].map(all)).join(" ");
    lists.show("tree", () => lists.list({
      title: "runs after", items: [["pay", [["order", [["customer", []]]]]], ["ship", []]],
      text: all, html: (it) => "<b>" + it[0] + "</b>", below: (it) => it[1]
    }));
  });
  expect(await texts(page, "section > ul > li > ul > li > ul b")).toEqual(["customer"]);
  await page.fill("#uml-filter", "customer");
  expect(await texts(page, "h3")).toEqual(["runs after (1 of 2)"]);
  expect(await texts(page, "li b")).toEqual(["pay", "order", "customer"]);
});

test("the items below a folded item show once it is unfolded or the filter finds them", async ({ page }) => {
  await panel(page, 1, 1);
  await page.evaluate(() => {
    const body = document.getElementById("uml-panel-body");
    const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), body);
    lists.show("notes", () => lists.list({
      title: "Notes", items: ["no SQL", ["2 libraries", ["calls x", "calls y"]]], text: String, fold: Array.isArray,
      html: (it) => "<b>" + (Array.isArray(it) ? it[0] : it) + "</b>", below: (it) => Array.isArray(it) ? it[1] : []
    }));
  });
  expect(await texts(page, "li b")).toEqual(["no SQL", "2 libraries"]);
  await page.click("summary");
  // The browser tells the page of it a moment later.
  await expect(page.locator("li b")).toHaveText(["no SQL", "2 libraries", "calls x", "calls y"]);
  await page.click("summary");
  await page.fill("#uml-filter", "calls y");
  expect(await texts(page, "li b")).toEqual(["2 libraries", "calls y"]);
  await expect(page.locator("#uml-panel-body details")).toHaveCount(0);
  // Where no item below has all the words, each of them stays.
  await page.fill("#uml-filter", "x,calls y");
  expect(await texts(page, "li b")).toEqual(["2 libraries", "calls x", "calls y"]);
});

test("items that are folded below one count each for itself", async ({ page }) => {
  await panel(page, 1, 1);
  await page.evaluate(() => {
    const body = document.getElementById("uml-panel-body");
    const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), body);
    const items = [["reads", Array.from({ length: 60 }, (_, i) => ["GET /" + i, []])], ["reads one", []], ["writes", []]];
    const text = (it) => it[0] + " " + it[1].map(text).join(" ");
    lists.show("accesses", () => lists.list({
      title: "accesses", items, text, html: (it) => "<b>" + it[0] + "</b>", groups: [(it) => it[0].slice(0, 5)],
      below: (it) => it[1], fold: (it) => it[1].length > 0, each: true
    }));
  });
  expect(await texts(page, "h3")).toEqual(["accesses (62)"]);
  expect(await texts(page, "summary")).toEqual(["reads 61", "write 1"]);
  await page.fill("#uml-filter", "reads /7");
  expect(await texts(page, "h3")).toEqual(["accesses (1 of 62)"]);
  expect(await texts(page, "li b")).toEqual(["reads", "GET /7"]);
});

// Shows entries [name, class] in a list with names, and returns how often it
// asked for the names of an entry.
const named = (page, items) => page.evaluate((items) => {
  let asked = 0;
  const lists = SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), document.getElementById("uml-panel-body"));
  lists.show("named", () => lists.list({
    title: "Used in", items, text: (it) => it[0], html: (it, name) => "<b>" + name + "</b>", groups: [(it) => it[1]],
    names: (it) => { asked++; return [it[0], SDMAP_LIST.short(it[1]) + "." + it[0], it[1] + "." + it[0]]; }
  }));
  return asked;
}, items);

test("entries of the same name show their class, as whole as they need it", async ({ page }) => {
  await panel(page, 1, 1);
  await named(page, [["get(id)", "shop.Cart"], ["get(name)", "shop.Order"], ["add()", "shop.Cart"], ["add(x)", "shop.Cart"], ["of()", "shop.a.Tax"], ["of()", "shop.b.Tax"]]);
  expect(await texts(page, "li b")).toEqual(["Cart.get(id)", "Order.get(name)", "add()", "add(x)", "shop.a.Tax.of()", "shop.b.Tax.of()"]);
  // The filter finds an entry by its class, and changes no name.
  await page.fill("#uml-filter", "order.get");
  expect(await texts(page, "li b")).toEqual(["Order.get(name)"]);
});

// The CLI has the rule in SdmapUml.Names (see drawing_rules_test.exs).
test("names are as short as the cases that all outputs share say", async ({ page }) => {
  await panel(page, 1, 1);
  const cases = JSON.parse(fs.readFileSync(path.join(__dirname, "golden", "naming.json"), "utf8"));
  const called = await page.evaluate((cases) => cases.map((c) => c.items.map(SDMAP_LIST.naming(c.items, (names) => names))), cases);
  expect(called).toEqual(cases.map((c) => c.called));
});

test("in the group of a class its name is not repeated", async ({ page }) => {
  await panel(page, 1, 1);
  const items = ["shop.Cart", "shop.Order"].flatMap((c) => Array.from({ length: 30 }, (_, i) => ["m" + i + "()", c]));
  await named(page, items);
  await page.locator("summary").first().click();
  await expect(page.locator("details li b").first()).toHaveText("m0()");
  await page.fill("#uml-filter", "m29");
  expect(await texts(page, "li b")).toEqual(["Cart.m29()", "Order.m29()"]);
});

test("the names of a list take work that grows with its entries", async ({ page }) => {
  await panel(page, 1, 1);
  const asked = (n) => named(page, Array.from({ length: n }, (_, i) => ["get()", "shop.C" + i]).concat([["get()", "shop.C0"]]));
  const [one, two] = [await asked(20), await asked(40)];
  expect(two).toBeLessThanOrEqual(2.2 * one);
});

test("20,000 entries in one group come in portions, each reachable", async ({ page }) => {
  await panel(page, 20000, 20000);
  expect(await texts(page, "h3")).toEqual(["Used in (20000)", "Properties (2)"]);
  const count = () => page.locator("section").first().locator("li").count();
  expect(await count()).toBeLessThanOrEqual(200);
  const before = await count();
  await page.locator("section").first().locator("li").last().scrollIntoViewIfNeeded();
  await expect.poll(count).toBeGreaterThan(before);
  // The last one, by the filter, whose field stays in view.
  await page.fill("#uml-filter", "m19999");
  expect(await texts(page, "li b")).toEqual(["m19999()"]);
  await expect(page.locator("#uml-filter")).toBeInViewport();
  await expect(page.locator("li b")).toBeInViewport();
});

// 20,000 entries block the page for 50 ms at most. Times vary from machine to
// machine, so the test counts the entries that are made.
test("what the page makes does not grow with the list", async ({ page }) => {
  await panel(page, 20000, 7);
  expect(await page.locator("li").count()).toBeLessThanOrEqual(202);
  await page.fill("#uml-filter", "m1");
  expect(await page.locator("li").count()).toBeLessThanOrEqual(200);
});

test("the search shows all hits, with their number, in portions", async ({ page }) => {
  test.skip(!fs.existsSync(path.join(mapsDir, "sample-app", "index.html")), "no sample-app map");
  await page.goto("file://" + path.join(mapsDir, "sample-app", "index.html"));
  await page.locator("#uml-search").fill("zz");
  await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
  await expect(page.locator("#uml-results .count")).toHaveText("No hits");
  await page.evaluate(() => {
    const index = SDMAP_UML.searchIndex(), one = index.entries.findIndex((e) => e[1] === "component");
    for (let i = 0; i < 250; i++) index.entries.push(["zz" + i, ...index.entries[one].slice(1)]);
    index.entries.slice(index.numbers.length).forEach((e, i) => index.numbers.push(1e8 + i));
    SDMAP_UML.search(index);
  });
  await page.locator("#uml-search").fill("zz2");
  await expect(page.locator("#uml-results .count")).toHaveText("61 hits");
  await expect(page.locator("#uml-results li")).toHaveCount(61);
  await page.locator("#uml-search").fill("ZZ");
  await expect(page.locator("#uml-results .count")).toHaveText("250 hits");
  await expect(page.locator("#uml-results li")).toHaveCount(100);
  for (const n of [200, 250]) {
    await page.locator("#uml-results").evaluate((e) => { e.scrollTop = e.scrollHeight; });
    await expect(page.locator("#uml-results li")).toHaveCount(n);
  }
  await expect(page.locator("#uml-results .count")).toBeInViewport();
  await page.locator("#uml-results li").last().press("Enter");
  await expect(page.locator("#uml-results")).toBeHidden();
  await expect(page.locator("#uml-panel h2")).toBeVisible();
});

test("a hit of the search shows its class where several have its name", async ({ page }) => {
  test.skip(!fs.existsSync(path.join(mapsDir, "sample-app", "index.html")), "no sample-app map");
  await page.goto("file://" + path.join(mapsDir, "sample-app", "index.html"));
  await page.evaluate(() => SDMAP_UML.loadSearch());
  await page.waitForFunction(() => SDMAP_UML.searchIndex() !== null);
  await page.evaluate(() => {
    const index = SDMAP_UML.searchIndex(), [one, two] = [index.paths.length, index.paths.length + 1];
    index.paths.push(["one", "box"], ["two", "box"], ["one"], ["two"]);
    Object.assign(index.roots, { one: "shop 1.0", two: "shop 2.0" });
    index.entries.push(
      ["zzPay(id)", "function", "shop.Order#zzPay(I)V", one, 1], ["zzPay(name)", "function", "shop.Cart#zzPay(S)V", one, 1],
      ["zzSum()", "function", "shop.a.Tax#zzSum()V", one, 1], ["zzSum()", "function", "shop.b.Tax#zzSum()V", one, 1],
      ["zzOnly()", "function", "shop.Cart#zzOnly()V", one, 1], ["zz9", "unit", "shop.Cart$zz9", one, 0], ["zz9", "unit", "shop.Order$zz9", one, 0],
      ["zzFile", "resource_file", "conf/zzFile", one, 0], ["zzFile", "resource_file", "conf/zzFile", two, 0],
      ["zzShop", "artifact", "artifact", one + 2, 0], ["zzShop", "artifact", "artifact", two + 2, 0]);
    index.entries.slice(index.numbers.length).forEach((e, i) => index.numbers.push(1e8 + i));
    SDMAP_UML.search(index);
  });
  await page.locator("#uml-search").fill("zz");
  expect(await texts(page, "#uml-results li")).toEqual([
    "Order.zzPay(id) function", "Cart.zzPay(name) function", "shop.a.Tax.zzSum() function", "shop.b.Tax.zzSum() function", "zzOnly() function",
    "Cart$zz9 unit", "Order$zz9 unit", "shop 1.0: conf/zzFile resource_file", "shop 2.0: conf/zzFile resource_file", "shop 1.0 artifact", "shop 2.0 artifact"]);
});

test("in a page, the filter finds the links of the element selected", async ({ page }) => {
  test.skip(!fs.existsSync(path.join(mapsDir, "sample-app", "index.html")), "no sample-app map");
  await page.goto("file://" + path.join(mapsDir, "sample-app", "index.html"));
  await page.locator("#uml-search").fill("OwnerService");
  await page.locator("#uml-results li").filter({ hasText: /component/ }).first().click();
  const out = page.locator("#uml-panel h3", { hasText: "Links out" }), all = await out.textContent();
  await page.fill("#uml-filter", "calls");
  await expect(out).toHaveText(/^Links out \(\d+ of \d+\)$/);
  for (const t of await texts(page, "#uml-panel .list li")) expect(t).toMatch(/calls/i);
  await page.fill("#uml-filter", "nothing is named so");
  await expect(page.locator("#uml-panel .list h3")).toHaveCount(0);
  await page.fill("#uml-filter", "");
  await expect(out).toHaveText(all);
});
