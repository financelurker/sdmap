// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

/** Placeholder with the real name and method names. */
public interface Query {
    Query setParameter(String name, Object value);

    int executeUpdate();
}
