// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.movies;

import org.springframework.data.neo4j.core.Neo4jClient;

/** Hands a query on to methods of its own, which may not use it. */
public class HandedClientQueries {
  private Neo4jClient client;
  private boolean on;

  public void sure() throws Exception {
    surely("MATCH (n:HandedSure) DELETE n");
  }

  public void possible() throws Exception {
    perhaps("MATCH (n:HandedPossible) DELETE n");
  }

  public void both() throws Exception {
    either("MATCH (n:HandedBoth) DELETE n");
  }

  public void caught() {
    tried("MATCH (n:HandedCaught) DELETE n");
  }

  private void surely(String cypher) throws Exception {
    client.query(cypher).run();
  }

  private void perhaps(String cypher) throws Exception {
    if (on) {
      client.query(cypher).run();
    }
  }

  private void either(String cypher) throws Exception {
    if (on) {
      client.query(cypher).run();
    } else {
      Runnable query = client.query(cypher);
      query.run();
    }
  }

  private void tried(String cypher) {
    try {
      check();
      client.query(cypher).run();
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
