// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import java.util.List;
import java.util.Map;
import java.util.Set;
import org.springframework.data.neo4j.core.schema.DynamicLabels;
import org.springframework.data.neo4j.core.schema.Node;
import org.springframework.data.neo4j.core.schema.Property;
import org.springframework.data.neo4j.core.schema.Relationship;

@Node({"Movie", "Film"})
public class Movie extends Work {
  static final String KIND = "movie";

  @Property("tagline")
  private String description;

  @Relationship(type = "ACTED_IN", direction = Relationship.Direction.INCOMING)
  private List<Role> actors;

  /** Without an annotation, the type is the name of the field: PRODUCED_BY. */
  private Person producedBy;

  /** The types of these relationships are the keys. */
  @Relationship private Map<String, List<Person>> others;

  @DynamicLabels private Set<String> genres;
  private transient int views;

  public Movie(String title) {
    this.title = title;
  }
}
