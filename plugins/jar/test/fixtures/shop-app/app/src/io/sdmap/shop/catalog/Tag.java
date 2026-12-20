// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToMany;
import jakarta.persistence.NamedQuery;

/** A tag of products; the inverse side of their join table. */
@Entity
@NamedQuery(name = "Tag.byName", query = "select t from Tag t where t.name = :name")
public class Tag {
  @Id private Long id;

  private String name;

  @ManyToMany(mappedBy = "tags")
  private java.util.List<Product> products;
}
