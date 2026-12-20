// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.order;

import java.time.LocalDate;

public class Order {
  private final long id;
  private final boolean open;
  private final LocalDate date;

  public Order(long id, boolean open, LocalDate date) {
    this.id = id;
    this.open = open;
    this.date = date;
  }

  public long id() {
    return id;
  }

  public boolean isOpen() {
    return open;
  }

  public LocalDate date() {
    return date;
  }
}
