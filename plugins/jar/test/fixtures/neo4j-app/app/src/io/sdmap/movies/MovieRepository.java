// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import java.util.List;
import org.springframework.data.neo4j.repository.Neo4jRepository;
import org.springframework.data.neo4j.repository.query.Query;

public interface MovieRepository extends Neo4jRepository<Movie, String> {
  List<Movie> findByReleasedGreaterThan(int year);

  List<Title> findTitlesByReleased(int year);

  long countByActorsPersonName(String name);

  void deleteByReleased(int year);

  @Query("MATCH (p:Person {name: $name})-[:ACTED_IN]->(m:#{#staticLabels}) RETURN m")
  List<Movie> ofActor(String name);

  @Query("MATCH (m:`:#{literal(#label)}`) SET m.seen = true")
  void see(String label);
}
