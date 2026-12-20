// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Column;
import jakarta.persistence.Id;
import jakarta.persistence.MappedSuperclass;

/** Fields every catalog entity stores in its own table. */
@MappedSuperclass
public abstract class BaseEntity {
  @Id private Long id;

  @Column(name = "created_at")
  private java.time.Instant createdAt;
}
