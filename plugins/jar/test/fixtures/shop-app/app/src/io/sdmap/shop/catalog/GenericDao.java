// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;

/** A generic DAO: its subclasses bind the entity. */
public abstract class GenericDao<T> {
  @PersistenceContext private EntityManager em;
  private final Class<T> type;

  protected GenericDao(Class<T> type) {
    this.type = type;
  }

  public T byId(Object id) {
    return em.find(type, id);
  }

  public void store(T entity) {
    em.persist(entity);
  }

  public void storeIf(T entity, boolean wanted) {
    if (wanted) {
      em.persist(entity);
    }
  }

  public void storeAs(T entity, boolean fresh) {
    if (fresh) {
      em.persist(entity);
    } else {
      em.merge(entity);
    }
  }
}
