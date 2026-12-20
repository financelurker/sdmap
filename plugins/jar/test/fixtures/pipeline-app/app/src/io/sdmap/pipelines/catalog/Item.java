// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.catalog;

public class Item {
  private final String id;
  private final boolean active;

  public Item(String id, boolean active) {
    this.id = id;
    this.active = active;
  }

  public String id() {
    return id;
  }

  public boolean isActive() {
    return active;
  }
}
