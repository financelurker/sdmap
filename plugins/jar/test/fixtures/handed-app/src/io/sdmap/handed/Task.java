// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

/** A named class of an interface of the JDK, with a method of its own. */
public class Task implements Runnable {
  private final Store store;

  public Task(Store store) {
    this.store = store;
  }

  @Override
  public void run() {
    store.save("task");
  }

  /** Hands itself over. */
  public void submit(java.util.concurrent.Executor executor) {
    executor.execute(this);
  }

  public Store getStore() {
    return store;
  }
}
