// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.flow;

public class Owner {
  private String name;
  private int visits;

  public String getName() {
    return name;
  }

  public void setName(String name) {
    this.name = name;
  }

  public boolean isNew() {
    return visits == 0;
  }

  public int visits() {
    return visits;
  }
}
