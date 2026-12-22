// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies.cinemas;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.neo4j.ogm.annotation.NodeEntity;
import org.neo4j.ogm.annotation.Properties;
import org.neo4j.ogm.annotation.Property;
import org.neo4j.ogm.annotation.Relationship;
import org.neo4j.ogm.annotation.Transient;

/** An entity of Neo4j-OGM: its id is the database's own. */
@NodeEntity(label = "Cinema")
public class Cinema {
  Long id;

  @Property(name = "cinema_name")
  String name;

  @Properties Map<String, Object> more;

  @Transient int visitors;

  /** The type comes from the field's name. */
  Chain ownedBy;

  @Relationship(type = "SCREENED_IN", direction = Relationship.Direction.INCOMING)
  List<Screening> screenings = new ArrayList<>();
}
