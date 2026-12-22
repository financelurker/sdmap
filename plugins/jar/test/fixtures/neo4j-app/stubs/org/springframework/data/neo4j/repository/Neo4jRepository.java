// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.springframework.data.neo4j.repository;

import java.util.Optional;

public interface Neo4jRepository<T, ID> {
  <S extends T> S save(S entity);

  Optional<T> findById(ID id);

  void deleteById(ID id);

  long count();
}
