// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.neo4j.driver;

public interface Driver {
  Session session();

  Runnable executableQuery(String query);
}
