// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.Query;

/** An object with a query, which several methods create. */
public record Held(Query query) {
    public void execute() {
        query.executeUpdate();
    }
}
