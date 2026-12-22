// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies.cinemas;

import java.util.Map;
import org.neo4j.ogm.session.SessionFactory;
import org.springframework.stereotype.Service;

/** Neo4j-OGM: by entity, by class and by Cypher. */
@Service
public class Cinemas {
  private final SessionFactory sessions;

  Cinemas(SessionFactory sessions) {
    this.sessions = sessions;
  }

  void add(Cinema cinema) {
    sessions.openSession().save(cinema);
  }

  void rename() {
    sessions.openSession().save(new Cinema(), 0);
  }

  void screen() {
    sessions.openSession().save(new Screening());
  }

  /** One relationship far: the chain, but not its place. */
  Cinema find(Long id) {
    return sessions.openSession().load(Cinema.class, id);
  }

  Cinema findWithPlaces(Long id) {
    return sessions.openSession().load(Cinema.class, id, -1);
  }

  long count() {
    return sessions.openSession().countEntitiesOfType(OpenAirCinema.class);
  }

  Iterable<Chain> chains() {
    return sessions
        .openSession()
        .query(Chain.class, "MATCH (c:Chain)<-[:OWNED_BY]-(:Cinema) RETURN c", Map.of());
  }

  void close(Chain chain) {
    sessions.openSession().delete(chain);
  }

  /** Any object: its class is not known. */
  void remove(Object any) {
    sessions.openSession().delete(any);
  }
}
