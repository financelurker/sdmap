// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.neo4j.driver;

import java.util.function.Function;

public interface Session extends AutoCloseable {
  Object run(String query);

  Object run(Query query);

  <T> T executeRead(Function<TransactionContext, T> work);

  void close();
}
