// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

/** What the callbacks reach. */
public final class Store {
  private int count;

  public void open() {
    count = 0;
  }

  public void save(String text) {
    count = count + text.length();
  }

  public void close() {
    count = -1;
  }
}
