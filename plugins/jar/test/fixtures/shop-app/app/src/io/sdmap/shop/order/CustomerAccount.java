// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.order;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToOne;

/** An entity without a migration: its table exists only through the entity. */
@Entity(name = "Customer")
public class CustomerAccount {
  @Id private Long accountId;

  private String displayName;

  @ManyToOne private PurchaseOrder lastOrder;
}
