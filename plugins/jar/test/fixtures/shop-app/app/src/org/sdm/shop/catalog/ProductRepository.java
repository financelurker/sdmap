// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.shop.catalog;

/** Products, through the catalog's base repository. */
public interface ProductRepository extends CatalogRepository<Product, Long> {
  long countByName(String name);
}
