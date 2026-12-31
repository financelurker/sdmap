// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

/** Placeholder with the real name and method names. */
public interface From<Z, X> extends Path<X> {
    <T, Y> Join<T, Y> join(String attributeName);
}
