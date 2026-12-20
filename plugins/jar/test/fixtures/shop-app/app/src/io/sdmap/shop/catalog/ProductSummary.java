// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.beans.factory.annotation.Value;

/** A view of a product that repositories return: closed getters and an open one. */
public interface ProductSummary {
  String getName();

  java.math.BigDecimal getPriceAmount();

  @Value("#{target.name + ' (' + target.price.currency + ')'}")
  String getLabel();
}
