// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;

/** A generic service over the application's own base repository. */
public abstract class NamedService<E> {
  private final NamedRepository<E> repository;

  protected NamedService(NamedRepository<E> repository) {
    this.repository = repository;
  }

  public E one(Long id) {
    return repository.findById(id).orElseThrow();
  }

  public boolean known(Long id) {
    return repository.findById(id).isPresent();
  }

  public void store(E entity) {
    repository.save(entity);
  }

  public void storeAndList(E entity, List<E> stored) {
    repository.save(entity);
    stored.add(entity);
  }
}
