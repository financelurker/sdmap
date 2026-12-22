// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.springframework.data.neo4j.core;

import java.util.List;

public class Neo4jTemplate {
  public native long count(Class<?> type);

  public native <T> List<T> findAll(Class<T> type);

  public native <T> List<T> findAll(String cypher, Class<T> type);

  public native <T> T save(T entity);

  public native <T> void deleteById(Object id, Class<T> type);
}
