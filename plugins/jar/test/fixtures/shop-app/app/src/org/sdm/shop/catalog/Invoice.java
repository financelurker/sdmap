// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.shop.catalog;

import jakarta.persistence.Entity;

/** A document in a table with the inherited columns too. */
@Entity
public class Invoice extends Document {
  private String number;
}
