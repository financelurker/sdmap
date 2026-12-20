// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Embeddable;

/** An amount in a currency, stored in the columns of the entity that embeds it. */
@Embeddable
public class Money {
  private java.math.BigDecimal amount;

  private String currency;
}
