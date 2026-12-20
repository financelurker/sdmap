// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.repository.NoRepositoryBean;

/** A base of the catalog's repositories, which bind its entity. */
@NoRepositoryBean
public interface CatalogRepository<E extends BaseEntity, K> extends JpaRepository<E, K> {
  List<E> findByVersion(long version);
}
