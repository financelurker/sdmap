// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lib;

/** A final class: its protected members cannot be reached from outside. */
public final class Sealed {
  public int size() {
    return 0;
  }

  protected int hidden() {
    return 1;
  }
}
