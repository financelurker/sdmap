// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies.cinemas;

import org.neo4j.ogm.annotation.EndNode;
import org.neo4j.ogm.annotation.RelationshipEntity;
import org.neo4j.ogm.annotation.StartNode;

/** A relationship from a film to a cinema, with a property. */
@RelationshipEntity(type = "SCREENED_IN")
public class Screening {
  Long id;

  @StartNode Film film;

  @EndNode Cinema cinema;

  String time;
}
