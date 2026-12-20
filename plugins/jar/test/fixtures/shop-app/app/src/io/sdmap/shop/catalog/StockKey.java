// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Embeddable;

/** The composite key of a stock level. */
@Embeddable
public class StockKey {
  private Long productId;

  private String warehouse;
}
