// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop;

/** Each object has an aspect of its own. */
public class Session {
  public void use() {
    Store.save("use");
  }
}
