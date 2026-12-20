// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.stereotype.Service;

/** Uses the catalog's repositories through methods of their bases. */
@Service
public class CatalogService {
  private final ProductRepository products;
  private final TagRepository tags;

  public CatalogService(ProductRepository products, TagRepository tags) {
    this.products = products;
    this.tags = tags;
  }

  public int recent(long version) {
    return products.findByVersion(version).size();
  }

  public List<ProductSummary> summaries(String name) {
    return products.queryByName(name, ProductSummary.class);
  }

  public Tag tag(String name) {
    return tags.findByName(name);
  }

  public void remove(Long id) {
    tags.deleteById(id);
  }
}
