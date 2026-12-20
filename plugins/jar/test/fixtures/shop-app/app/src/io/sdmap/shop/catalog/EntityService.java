// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;

/** A generic service over a Spring Data repository of its entity. */
public abstract class EntityService<K, E> {
  private final JpaRepository<E, K> repository;

  protected EntityService(JpaRepository<E, K> repository) {
    this.repository = repository;
  }

  public E keep(E entity) {
    return repository.save(entity);
  }

  public E update(E entity) {
    return keep(entity);
  }

  public Iterable<E> all() {
    return repository.findAll();
  }
}
