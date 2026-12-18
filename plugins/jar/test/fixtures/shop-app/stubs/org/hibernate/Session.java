// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.hibernate;

import jakarta.persistence.Query;

/** Placeholder with the real name and method names. */
public interface Session {
    <T> T get(Class<T> entityType, Object id);

    Object save(Object object);

    void delete(Object object);

    Query createQuery(String queryString);

    Query createNativeQuery(String sqlString);
}
