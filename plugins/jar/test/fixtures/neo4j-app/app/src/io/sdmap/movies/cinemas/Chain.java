// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies.cinemas;

import org.neo4j.ogm.annotation.GeneratedValue;
import org.neo4j.ogm.annotation.Id;
import org.neo4j.ogm.annotation.NodeEntity;
import org.neo4j.ogm.annotation.Relationship;

/** Generates its own ids, which are a property. */
@NodeEntity
public class Chain {
  @Id
  @GeneratedValue(strategy = Chain.class)
  String key;

  @Relationship("BASED_IN")
  Place place;
}
