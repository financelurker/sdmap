// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.movies;

import org.neo4j.driver.Session;

/** Hands a query on to methods of its own, which may not use it. */
public class HandedQueries {
  private Session session;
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
    session.run(cypher);
  }

  private void perhaps(String cypher) throws Exception {
    if (on) {
      session.run(cypher);
    }
  }

  private void either(String cypher) throws Exception {
    if (on) {
      session.run(cypher);
    } else {
      session.run(cypher).toString();
    }
  }

  private void tried(String cypher) {
    try {
      check();
      session.run(cypher);
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
