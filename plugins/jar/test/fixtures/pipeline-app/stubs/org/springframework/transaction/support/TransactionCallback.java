// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.transaction.support;

import org.springframework.transaction.TransactionStatus;

/** Placeholder for the Spring interface of the same name. */
public interface TransactionCallback<T> {
  T doInTransaction(TransactionStatus status);
}
