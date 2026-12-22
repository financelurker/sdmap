// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import java.util.List;
import org.springframework.data.neo4j.core.schema.GeneratedValue;
import org.springframework.data.neo4j.core.schema.Id;
import org.springframework.data.neo4j.core.schema.Node;
import org.springframework.data.neo4j.core.schema.Relationship;

@Node
public class Person {
  /** The database's own id, no property. */
  @Id @GeneratedValue private Long id;

  private String name;

  @Relationship("LIVES_IN")
  private City city;

  /** Leads back in a circle. */
  @Relationship("ACTED_IN")
  private List<Movie> movies;
}
