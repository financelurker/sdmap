// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.neo4j.ogm.session;

import java.io.Serializable;
import java.util.Collection;
import java.util.Map;

public interface Session {
  <T> void save(T object);

  <T> void save(T object, int depth);

  <T> void delete(T object);

  <T> void deleteAll(Class<T> type);

  <T, I extends Serializable> T load(Class<T> type, I id);

  <T, I extends Serializable> T load(Class<T> type, I id, int depth);

  long countEntitiesOfType(Class<?> type);

  <T> Iterable<T> query(Class<T> type, String cypher, Map<String, ?> parameters);
}
