// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository.support;

import jakarta.persistence.EntityManager;
import java.util.Optional;
import org.springframework.data.jpa.repository.JpaRepository;

/** Placeholder with the real name and method names. */
public class SimpleJpaRepository<T, ID> implements JpaRepository<T, ID> {
    public SimpleJpaRepository(Class<T> domainClass, EntityManager em) {}

    protected Class<T> getDomainClass() {
        return null;
    }

    public <S extends T> S save(S entity) {
        return entity;
    }

    public Optional<T> findById(ID id) {
        return Optional.empty();
    }

    public Iterable<T> findAll() {
        return null;
    }

    public long count() {
        return 0;
    }

    public void deleteById(ID id) {}

    public void flush() {}
}
