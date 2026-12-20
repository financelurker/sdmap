// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.rest.core.annotation.RepositoryRestResource;
import org.springframework.data.rest.core.annotation.RestResource;

/**
 * Tags, through a base that binds the ID and leaves the entity open, and a fragment; queries with
 * the entity name as SpEL and named queries for its methods. Spring Data REST exports it under
 * a path of its own, with one search hidden.
 */
@RepositoryRestResource(path = "labels")
public interface TagRepository extends NamedRepository<Tag>, TagRepositoryCustom {
  @RestResource(path = "prefixed")
  @Query("select t from #{#entityName} t where t.name like :prefix")
  List<Tag> byPrefix(String prefix);

  List<Tag> byName(String name);

  @RestResource(exported = false)
  List<Tag> trending();
}
