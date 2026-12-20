// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.NamedNativeQuery;

/** A file attached to a document; the document keeps its foreign key here. */
@Entity
@NamedNativeQuery(name = "Attachment.large", query = "SELECT * FROM attachment WHERE size > 1000")
public class Attachment {
  @Id private Long id;

  private long size;
}
