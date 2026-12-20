// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import java.util.List;

/** The code of the tag repository's fragment. */
public class TagRepositoryImpl implements TagRepositoryCustom {
  @PersistenceContext private EntityManager em;

  public List<Tag> findPopular() {
    return em.createQuery("select t from Tag t where t.name is not null", Tag.class)
        .getResultList();
  }
}
