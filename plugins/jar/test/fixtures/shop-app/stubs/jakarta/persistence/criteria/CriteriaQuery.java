// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

/** Placeholder with the real name. */
public interface CriteriaQuery<T> {
    <X> Root<X> from(Class<X> entityClass);
}
