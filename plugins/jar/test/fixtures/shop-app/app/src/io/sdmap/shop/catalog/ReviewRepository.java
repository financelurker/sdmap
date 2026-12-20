// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.data.mongodb.repository.MongoRepository;
import org.springframework.data.rest.core.annotation.RepositoryRestResource;

/** Reviews in MongoDB, whose data access SDM does not analyze; not exported over REST. */
@RepositoryRestResource(exported = false)
public interface ReviewRepository extends MongoRepository<Review, String> {
  List<Review> findByText(String text);
}
