// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.stereotype.Service;

/**
 * Uses the generic service through its subclass and the generic DAO
 * through a field of its generic type.
 */
@Service
public class CatalogAdmin {
  private final ProductCatalogService products;
  private final GenericDao<Tag> tags;

  public CatalogAdmin(ProductCatalogService products, GenericDao<Tag> tags) {
    this.products = products;
    this.tags = tags;
  }

  public Product change(Product product) {
    return products.update(product);
  }

  public Product rename(Product product) {
    return products.rename(product);
  }

  public Tag tag(Long id) {
    return tags.byId(id);
  }
}
