// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.jdbc.core;

import java.sql.Connection;

/** Placeholder with the real name and method names. */
public interface ConnectionCallback<T> {
    T doInConnection(Connection connection);
}
