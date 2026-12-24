// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.function.Supplier;

/** Keeps lambdas and method references in fields and calls them later. */
public class Registry {
  private final Map<String, Consumer<String>> byName = new HashMap<>();
  private final List<Runnable> steps = new ArrayList<>();
  private final Consumer<String> sink = this::first;
  private final Supplier<String> source;
  private final Store store;

  public Registry(Store store, Supplier<String> source) {
    this.store = store;
    this.source = source;
    byName.put("first", this::first);
    steps.add(this::second);
  }

  /** A caller passes the lambda for the parameter. */
  public static Registry create(Store store) {
    Registry registry = new Registry(store, Registry::text);
    registry.register(() -> store.save("step"));
    return registry;
  }

  public void register(Runnable step) {
    steps.add(step);
  }

  /** One method reference lies in the map. */
  public void named(String name) {
    byName.get(name).accept(name);
  }

  /** The field holds the method reference itself. */
  public void direct(String text) {
    sink.accept(text);
  }

  /** The constructor stores what its caller passes. */
  public String passed() {
    return source.get();
  }

  /** Two lie in the list: which one a step is, the code does not tell. */
  public void all() {
    for (Runnable step : steps) {
      step.run();
    }
  }

  void first(String name) {
    store.save(name);
  }

  void second() {
    store.close();
  }

  static String text() {
    return "text";
  }
}
