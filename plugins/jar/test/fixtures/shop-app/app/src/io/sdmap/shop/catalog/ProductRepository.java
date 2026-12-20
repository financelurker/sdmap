// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.data.jpa.repository.Query;

/** Products, through the catalog's base repository, and their projections. */
public interface ProductRepository extends CatalogRepository<Product, Long> {
  long countByName(String name);

  List<ProductSummary> findByName(String name);

  List<ProductLabel> readByName(String name);

  <T> List<T> queryByName(String name, Class<T> type);

  List<ProductView> findViewsByName(String name);

  List<Product> findByTags_NameOrderByNameAsc(String tag);

  long countByPriceAmountGreaterThan(java.math.BigDecimal amount);

  @Query("select new io.sdmap.shop.catalog.ProductLine(p.id, p.name) from Product p")
  List<ProductLine> lines();

  @Query(
      value = "SELECT p.name AS name, p.price_amount AS priceAmount FROM product p",
      nativeQuery = true)
  List<ProductSummary> summaries();
}
