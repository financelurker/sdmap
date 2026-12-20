// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Entity;
import jakarta.persistence.Table;

/** A payment whose own fields are in a table of its own, joined to the payment by id. */
@Entity
@Table(name = "card_payment")
public class CardPayment extends Payment {
  private String cardLast4;
}
