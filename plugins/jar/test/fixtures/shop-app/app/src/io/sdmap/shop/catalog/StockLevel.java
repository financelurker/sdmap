// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.EmbeddedId;
import jakarta.persistence.Entity;

/** An entity whose id is an embeddable: both its fields are the primary key. */
@Entity
public class StockLevel {
  @EmbeddedId private StockKey key;

  private int quantity;
}
