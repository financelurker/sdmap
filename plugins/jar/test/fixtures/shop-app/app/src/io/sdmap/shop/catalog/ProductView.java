// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;

/** A projection with a nested projection of the product's tags. */
public interface ProductView {
  String getName();

  List<TagView> getTags();
}
