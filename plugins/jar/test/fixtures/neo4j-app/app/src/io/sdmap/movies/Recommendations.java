// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import java.util.Map;
import org.neo4j.driver.Driver;
import org.neo4j.driver.Query;
import org.neo4j.driver.Session;

/** The Neo4j Java driver without Spring Data. */
public class Recommendations {
  private final Driver driver;

  Recommendations(Driver driver) {
    this.driver = driver;
  }

  public Object similar(String title) {
    try (Session session = driver.session()) {
      return session.executeRead(
          tx ->
              tx.run(
                  "MATCH (:Movie {title: $title})<-[:ACTED_IN]-(p:Person) RETURN p",
                  Map.of("title", title)));
    }
  }

  public void rate() {
    driver
        .executableQuery("MATCH (m:Movie) MERGE (u:User {name: $u})-[r:RATED]->(m) SET r.stars = 5")
        .run();
  }

  public void clean() {
    try (Session session = driver.session()) {
      session.run(new Query("CALL db.awaitIndexes()"));
      delete(session, "Studio");
    }
  }

  private void delete(Session session, String label) {
    session.run("MATCH (n:" + label + ") DETACH DELETE n");
  }

  public void run(Session session, java.util.Scanner input) {
    session.run(input.next());
  }
}
