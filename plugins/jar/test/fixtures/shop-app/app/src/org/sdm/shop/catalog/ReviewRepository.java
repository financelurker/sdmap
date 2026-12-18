// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.shop.catalog;

import java.util.List;
import org.springframework.data.mongodb.repository.MongoRepository;

/** Reviews in MongoDB, whose data access SDM does not analyze. */
public interface ReviewRepository extends MongoRepository<Review, String> {
  List<Review> findByText(String text);
}
