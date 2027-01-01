// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.concurrent.CompletableFuture;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/** Callbacks for a result or an error, and for a transaction. */
class States {
  private final Pools.Pool pool;

  States(Pools.Pool pool) {
    this.pool = pool;
  }

  void failed() {
    CompletableFuture.runAsync(
            () -> {
              throw new IllegalStateException();
            })
        .whenComplete((result, error) -> ended(error));
  }

  void open() {
    CompletableFuture.runAsync(() -> ended(null)).whenComplete((result, error) -> ended(error));
  }

  void ended(Throwable error) {}

  void inPool() {
    pool.execute(() -> ended(null));
  }

  void afterCommit() {
    TransactionSynchronizationManager.registerSynchronization(
        new TransactionSynchronization() {
          @Override
          public void suspend() {
            ended(null);
          }

          @Override
          public void afterCommit() {
            ended(null);
          }
        });
  }
}
