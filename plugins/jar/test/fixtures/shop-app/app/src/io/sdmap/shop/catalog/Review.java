// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.data.mongodb.core.mapping.Document;

/** A review of a product, stored in MongoDB. */
@Document(collection = "reviews")
public class Review {
  private String id;

  private String text;
}
