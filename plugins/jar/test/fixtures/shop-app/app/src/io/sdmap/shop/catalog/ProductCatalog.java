// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

/** The products of the catalog, as other packages see them. */
public interface ProductCatalog {
  Product keep(Product product);
}
