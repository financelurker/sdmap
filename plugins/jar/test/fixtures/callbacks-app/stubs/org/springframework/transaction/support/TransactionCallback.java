// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.transaction.support;

/** Placeholder with the real name; the real parameter is a `TransactionStatus`. */
public interface TransactionCallback<T> {
    T doInTransaction(Object status);
}
