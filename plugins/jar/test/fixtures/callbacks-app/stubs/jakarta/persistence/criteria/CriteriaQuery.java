// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

/** Placeholder with the real name and method names. */
public interface CriteriaQuery<T> {
    <X> Root<X> from(Class<X> entityClass);

    CriteriaQuery<T> select(Expression<? extends T> selection);

    CriteriaQuery<T> where(Expression<Boolean> restriction);
}
