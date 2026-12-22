// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import org.springframework.data.neo4j.core.Neo4jClient;
import org.springframework.stereotype.Service;

@Service
public class Statistics {
  private final Neo4jClient client;

  Statistics(Neo4jClient client) {
    this.client = client;
  }

  public void rank() {
    client.query("CALL gds.pageRank.stream('movies') YIELD nodeId RETURN nodeId").run();
  }

  public void clear(String user) {
    remove("RATED", user);
  }

  private void remove(String type, String user) {
    client.query("MATCH (:User {name: '" + user + "'})-[r:" + type + "]->() DELETE r").run();
  }

  public void run(java.util.Scanner input) {
    client.query(input.next()).run();
  }
}
