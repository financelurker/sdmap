// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.neo4j.driver;

import java.util.Map;

public interface TransactionContext {
  Object run(String query, Map<String, Object> parameters);
}
