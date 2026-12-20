// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.pricing;

public class Price {
  private final long orderId;
  private final long cents;

  public Price(long orderId, long cents) {
    this.orderId = orderId;
    this.cents = cents;
  }

  public long orderId() {
    return orderId;
  }

  public long cents() {
    return cents;
  }
}
