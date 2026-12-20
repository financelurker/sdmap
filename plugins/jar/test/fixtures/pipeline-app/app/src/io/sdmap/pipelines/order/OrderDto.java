// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.order;

import java.time.LocalDate;

public class OrderDto {
  private final long id;
  private final LocalDate date;

  public OrderDto(long id, LocalDate date) {
    this.id = id;
    this.date = date;
  }

  public long id() {
    return id;
  }

  public LocalDate date() {
    return date;
  }
}
