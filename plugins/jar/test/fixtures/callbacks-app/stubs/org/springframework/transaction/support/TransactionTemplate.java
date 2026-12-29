// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.transaction.support;

import java.util.function.Consumer;

/** Placeholder with the real name. */
public class TransactionTemplate {
    public final void setReadOnly(boolean readOnly) {}

    public void executeWithoutResult(Consumer<Object> action) {}

    public <T> T execute(TransactionCallback<T> action) {
        return action.doInTransaction(null);
    }
}
