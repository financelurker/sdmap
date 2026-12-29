// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

import jakarta.persistence.criteria.CriteriaBuilder;
import jakarta.persistence.criteria.CriteriaDelete;

/** Placeholder with the real name and method names. */
public interface EntityManager {
    void persist(Object entity);

    <T> T find(Class<T> entityClass, Object primaryKey);

    void detach(Object entity);

    Query createQuery(String qlString);

    Query createQuery(CriteriaDelete<?> deleteQuery);

    Query createNativeQuery(String sqlString);

    Query createNamedQuery(String name);

    CriteriaBuilder getCriteriaBuilder();
}
