// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

/** Placeholder with the real name and method names. */
public interface CriteriaBuilder {
    <T> CriteriaDelete<T> createCriteriaDelete(Class<T> targetEntity);

    <T> CriteriaQuery<T> createQuery(Class<T> resultClass);

    Predicate equal(Expression<?> expression, Object value);
}
