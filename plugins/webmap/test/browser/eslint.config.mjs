// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Dead code in the scripts of the web map (`npm run lint`).
export default [
  {
    files: ["priv/app/*.js"],
    languageOptions: { sourceType: "script", ecmaVersion: 2022 },
    rules: {
      "no-unused-vars": ["error", { caughtErrors: "none" }],
      "no-unreachable": "error",
      "no-useless-assignment": "error",
      "no-constant-condition": "error",
      "no-dupe-else-if": "error",
      "no-useless-return": "error",
    },
  },
];
