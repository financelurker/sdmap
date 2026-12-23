// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

/** A class of the JDK that calls back the method it leaves open. */
public class Worker extends Thread {
  private final Store store;

  public Worker(Store store) {
    this.store = store;
  }

  @Override
  public void run() {
    store.save("worker");
  }
}
