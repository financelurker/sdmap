// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository.support;

import jakarta.persistence.EntityManager;

/** Placeholder with the real name. The real method returns the factory as its super type. */
public abstract class JpaRepositoryFactoryBean<T> {
    protected abstract JpaRepositoryFactory createRepositoryFactory(EntityManager em);
}
