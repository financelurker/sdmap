// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import java.util.List;
import org.springframework.data.neo4j.core.Neo4jTemplate;
import org.springframework.stereotype.Service;

@Service
public class Catalog {
  private final MovieRepository movies;
  private final Neo4jTemplate template;

  Catalog(MovieRepository movies, Neo4jTemplate template) {
    this.movies = movies;
    this.template = template;
  }

  public Movie add(String title) {
    return movies.save(new Movie(title));
  }

  public Movie store(String title) {
    return template.save(new Movie(title));
  }

  public List<City> cities() {
    return template.findAll(City.class);
  }

  public long people() {
    return template.count(Person.class);
  }

  public void removeCity(String code) {
    template.deleteById(code, City.class);
  }

  public List<City> inhabited() {
    return template.findAll("MATCH (c:City)<-[:LIVES_IN]-() RETURN c", City.class);
  }

  public void found() {
    put(new City());
  }

  private void put(Object node) {
    template.save(node);
  }
}
