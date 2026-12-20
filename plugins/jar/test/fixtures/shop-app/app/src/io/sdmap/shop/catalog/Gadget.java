// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Entity;

/** A product with the default discriminator value, its entity name. */
@Entity
public class Gadget extends Product {
  private int warrantyMonths;
}
