// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Entity;
import jakarta.persistence.ManyToMany;
import jakarta.persistence.NamedStoredProcedureQuery;

/** A document in a table with the inherited columns too. */
@Entity
@NamedStoredProcedureQuery(name = "Invoice.close", procedureName = "close_invoice")
public class Invoice extends Document {
  private String number;

  @ManyToMany private java.util.List<Tag> labels;
}
