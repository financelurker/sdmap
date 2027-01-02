// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import jakarta.persistence.EntityManager;
import org.springframework.data.jpa.repository.support.SimpleJpaRepository;

/** The base class of the repositories. */
public class LabelBase<T> extends SimpleJpaRepository<T, Long> implements Checked<T> {
    public LabelBase(Class<T> domainClass, EntityManager em) {
        super(domainClass, em);
    }

    @Override
    public T save(String reason, T entity) {
        return save(entity);
    }
}
