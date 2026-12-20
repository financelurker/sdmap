// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.DiscriminatorValue;
import jakarta.persistence.Entity;

/** A product with its own discriminator value. */
@Entity
@DiscriminatorValue("BOOK")
public class Book extends Product {
  private String isbn;
}
