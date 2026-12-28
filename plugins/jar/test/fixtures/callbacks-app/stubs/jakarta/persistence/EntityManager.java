// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

/** Placeholder with the real name and method names. */
public interface EntityManager {
    void persist(Object entity);

    <T> T find(Class<T> entityClass, Object primaryKey);

    void detach(Object entity);

    Query createQuery(String qlString);
}
