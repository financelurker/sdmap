// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

import jakarta.persistence.criteria.CriteriaBuilder;
import jakarta.persistence.criteria.CriteriaDelete;

/** Placeholder with the real name and method names. */
public interface EntityManager {
    void persist(Object entity);

    <T> T find(Class<T> entityClass, Object primaryKey);

    <T> T getReference(Class<T> entityClass, Object primaryKey);

    void remove(Object entity);

    void detach(Object entity);

    Query createQuery(String qlString);

    <T> TypedQuery<T> createQuery(String qlString, Class<T> resultClass);

    Query createQuery(CriteriaDelete<?> deleteQuery);

    Query createNativeQuery(String sqlString);

    Query createNamedQuery(String name);

    CriteriaBuilder getCriteriaBuilder();
}
