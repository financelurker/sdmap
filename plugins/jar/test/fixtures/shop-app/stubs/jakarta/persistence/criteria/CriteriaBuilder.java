// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

/** Placeholder with the real name. */
public interface CriteriaBuilder {
    <T> CriteriaQuery<T> createQuery(Class<T> resultClass);

    <T> CriteriaUpdate<T> createCriteriaUpdate(Class<T> targetEntity);

    <T> CriteriaDelete<T> createCriteriaDelete(Class<T> targetEntity);
}
