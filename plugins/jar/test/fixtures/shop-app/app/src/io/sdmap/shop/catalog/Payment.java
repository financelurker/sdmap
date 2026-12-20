// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.AttributeOverride;
import jakarta.persistence.AttributeOverrides;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Inheritance;
import jakarta.persistence.InheritanceType;

/** The root of a joined hierarchy; renames a column of its mapped superclass. */
@Entity
@Inheritance(strategy = InheritanceType.JOINED)
@AttributeOverrides({@AttributeOverride(name = "createdAt", column = @Column(name = "paid_at"))})
public class Payment extends BaseEntity {
  private String status;
}
