// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.orm.hibernate5;

import java.io.Serializable;
import java.util.List;

/** Placeholder with the real name and method names. */
public class HibernateTemplate {
    public <T> T get(Class<T> entityClass, Serializable id) {
        return null;
    }

    public List<?> find(String queryString, Object... values) {
        return null;
    }

    public int bulkUpdate(String queryString, Object... values) {
        return 0;
    }

    public Serializable save(Object entity) {
        return null;
    }

    public void delete(Object entity) {
    }
}
