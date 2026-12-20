// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.order;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import jakarta.persistence.Transient;

/** An order, in the table created by the Flyway migrations. */
@Entity
@Table(name = "orders", schema = "shop")
public class PurchaseOrder {
  @Id private Long id;

  @Column(name = "customer_name")
  private String customer;

  private String status;

  @Transient private String note;

  private static final int MAX_ITEMS = 10;
}
