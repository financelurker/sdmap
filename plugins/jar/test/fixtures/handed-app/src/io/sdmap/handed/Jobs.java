// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.List;
import java.util.concurrent.Executor;
import java.util.function.Supplier;

/** Methods that hand objects of the application to code of the JDK. */
public class Jobs {
  private final Executor executor;
  private final Store store;

  public Jobs(Executor executor, Store store) {
    this.executor = executor;
    this.store = store;
  }

  /** A named class as an argument, between two calls. */
  public void named() {
    store.open();
    executor.execute(new Task(store));
    store.close();
  }

  /** An anonymous class as an argument. */
  public void anonymous() {
    executor.execute(
        new Runnable() {
          @Override
          public void run() {
            store.save("anonymous");
          }
        });
  }

  /** A method that the class inherits from the JDK runs the object. */
  public void started() {
    new Worker(store).start();
  }

  /** Setting a property by an inherited setter hands nothing over. */
  public Thread configured() {
    Worker worker = new Worker(store);
    worker.setName("worker");
    return worker;
  }

  /** A call through an interface of the JDK on an object made here. */
  public String direct() {
    Supplier<String> names = new Loader(store);
    return names.get();
  }

  /** As a plain object, nothing of the application can be called. */
  public void kept(List<Object> list) {
    list.add(new Task(store));
  }
}
