// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

import jakarta.persistence.criteria.CriteriaBuilder;

/** Placeholder with the real name and method names. */
public interface EntityManager {
    void persist(Object entity);

    <T> T merge(T entity);

    void remove(Object entity);

    void refresh(Object entity);

    <T> T find(Class<T> entityClass, Object primaryKey);

    <T> T getReference(Class<T> entityClass, Object primaryKey);

    Query createQuery(String qlString);

    <T> TypedQuery<T> createQuery(String qlString, Class<T> resultClass);

    Query createNativeQuery(String sqlString);

    Query createNamedQuery(String name);

    <T> TypedQuery<T> createNamedQuery(String name, Class<T> resultClass);

    StoredProcedureQuery createStoredProcedureQuery(String procedureName);

    StoredProcedureQuery createNamedStoredProcedureQuery(String name);

    CriteriaBuilder getCriteriaBuilder();
}
