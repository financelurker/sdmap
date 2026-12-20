// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.data.repository.CrudRepository;

/** A base without @NoRepositoryBean: its entity is a type variable. */
public interface NamedRepository<N> extends CrudRepository<N, Long> {
  N findByName(String name);
}
