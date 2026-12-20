// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.stereotype.Service;

/** The generic service bound to products. */
@Service
public class ProductCatalogService extends EntityService<Long, Product> implements ProductCatalog {
  public ProductCatalogService(ProductRepository products) {
    super(products);
  }

  public Product rename(Product product) {
    return super.keep(product);
  }
}
