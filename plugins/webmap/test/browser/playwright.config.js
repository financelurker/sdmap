// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Browser tests of the web map's UML view. They open maps that were built
// before the run, from the directory in SDM_BROWSER_MAPS: one directory per
// map, each with its index.html. See README.md.

const { defineConfig } = require("@playwright/test");

module.exports = defineConfig({
  testDir: ".",
  testMatch: "*.spec.js",
  timeout: 300000,
  fullyParallel: false,
  workers: 1,
  retries: 0,
  reporter: [["list"]],
  outputDir: "test-results/output",
  use: {
    browserName: "chromium",
    viewport: { width: 1400, height: 900 },
    deviceScaleFactor: 1,
    actionTimeout: 15000,
    launchOptions: process.env.SDM_CHROMIUM ? { executablePath: process.env.SDM_CHROMIUM } : {}
  }
});
