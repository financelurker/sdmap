// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.function.Supplier;

/** Keeps objects of its own classes behind interfaces of the JDK. */
public class Plans {
  /** Each constant keeps a lambda. */
  public enum Step {
    OPEN(Store::open),
    CLOSE(store -> store.close());

    private final Consumer<Store> action;

    Step(Consumer<Store> action) {
      this.action = action;
    }

    public Consumer<Store> action() {
      return action;
    }
  }

  /** Has a method of its own that collections have, too. */
  public static class Batch extends ArrayList<String> implements Runnable {
    private final Store store;

    public Batch(Store store) {
      this.store = store;
    }

    @Override
    public void run() {
      store.save("batch");
    }

    @Override
    public boolean isEmpty() {
      return false;
    }
  }

  private static final Runnable NOTHING = () -> {};
  private static final Map<String, Runnable> SHARED = new HashMap<>();
  private static Supplier<String> last;

  static {
    SHARED.put("task", new Task(null));
  }

  private final Store store;
  private final Supplier<String> loader;
  private final Map<String, Runnable> byName;
  private final List<Runnable> batches = new ArrayList<>();

  public Plans(Store store) {
    this.store = store;
    this.loader = new Loader(store);
    this.byName = Map.of("task", new Task(store));
    batches.add(new Batch(store));
  }

  public String field() {
    return loader.get();
  }

  public void map() {
    byName.get("task").run();
  }

  public void each() {
    batches.forEach(Runnable::run);
  }

  public void eachByLambda() {
    batches.forEach(batch -> batch.run());
  }

  /** Asks the list, not the batch in it. */
  public boolean none() {
    return batches.isEmpty();
  }

  public void constant() {
    Step.OPEN.action.accept(store);
  }

  public void getter() {
    Step.OPEN.action().accept(store);
  }

  private Runnable task() {
    return new Task(store);
  }

  public void returned() {
    task().run();
  }

  private void run(Runnable runnable) {
    runnable.run();
  }

  public void passed() {
    run(new Task(store));
  }

  public void staticLambda() {
    NOTHING.run();
  }

  public void staticMap() {
    SHARED.get("task").run();
  }

  private static Supplier<String> last() {
    return last;
  }

  public static void remember(Store store) {
    last = new Loader(store);
  }

  public String staticGetter() {
    return last().get();
  }
}
