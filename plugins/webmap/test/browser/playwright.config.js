// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Browser tests of the web map's UML view, in Chromium and Firefox. They open maps that were built
// before the run, from the directory in SDMAP_BROWSER_MAPS: one directory per
// map, each with its index.html. See README.md.

const { defineConfig } = require("@playwright/test");

module.exports = defineConfig({
  testDir: ".",
  testMatch: "*.spec.js",
  timeout: 300000,
  // The tests are independent, each opens its own page, and they mostly
  // wait for the camera to rest, so several can run side by side.
  // SDMAP_BROWSER_WORKERS sets how many (CI uses one per core of its runner);
  // without it, Playwright uses half the CPU cores.
  fullyParallel: true,
  workers: process.env.SDMAP_BROWSER_WORKERS ? Number(process.env.SDMAP_BROWSER_WORKERS) : undefined,
  retries: 0,
  reporter: [["list"]],
  outputDir: "test-results/output",
  use: {
    viewport: { width: 1400, height: 900 },
    deviceScaleFactor: 1,
    actionTimeout: 15000
  },
  // Chromium and Firefox draw SVG differently, and uml.js has one path
  // for Firefox (see camera in uml.js), so the tests run in both.
  // SDMAP_BROWSER_ENGINES picks some of them, for example "chromium".
  projects: [
    {
      name: "chromium",
      use: {
        browserName: "chromium",
        launchOptions: process.env.SDMAP_CHROMIUM ? { executablePath: process.env.SDMAP_CHROMIUM } : {}
      }
    },
    { name: "firefox", use: { browserName: "firefox" } }
  ].filter((p) => !process.env.SDMAP_BROWSER_ENGINES || process.env.SDMAP_BROWSER_ENGINES.split(",").includes(p.name))
});
