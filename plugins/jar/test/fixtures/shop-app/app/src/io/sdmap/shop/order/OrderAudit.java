// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.order;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/** An audit entry: the table name comes from the naming strategy (order_audit). */
@Entity
@Table(schema = "shop")
public class OrderAudit {
  @Id private Long id;

  private String note;

  @ManyToOne
  @JoinColumn(name = "order_id")
  private PurchaseOrder order;
}
