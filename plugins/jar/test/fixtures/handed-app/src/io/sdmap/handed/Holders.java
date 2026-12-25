// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.beans.PropertyChangeEvent;
import java.beans.PropertyChangeListener;
import java.beans.PropertyChangeSupport;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.function.Consumer;
import java.util.stream.Stream;

/** Keeps code in objects of the JDK, which run it later. */
class Holders {
  static class Job implements Callable<String> {
    private final String name;

    Job(String name) {
      this.name = name;
    }

    public String call() {
      return name;
    }
  }

  static class Audit implements PropertyChangeListener {
    public void propertyChange(PropertyChangeEvent event) {}
  }

  static class Session extends ThreadLocal<String> {
    @Override
    protected String initialValue() {
      return "session";
    }

    public void close() {}
  }

  private static final ThreadLocal<String> NAME = ThreadLocal.withInitial(() -> load());
  private static final Session SESSION = new Session();
  private static final Comparator<String> ORDER = (a, b) -> a.length() - b.length();

  private final Thread thread = new Thread(this::work);
  private final PropertyChangeSupport changes = new PropertyChangeSupport(this);
  private final Consumer<String> both = ((Consumer<String>) this::first).andThen(this::second);
  private final Map<String, List<Runnable>> lists = new HashMap<>();
  private final Runnable[] array = {this::work};
  private final Audit audit = new Audit();

  static String load() {
    return "name";
  }

  void work() {}

  void first(String text) {}

  void second(String text) {}

  void register() {
    changes.addPropertyChangeListener(audit);
    changes.addPropertyChangeListener(new Audit());
    lists.computeIfAbsent("a", key -> new ArrayList<>()).add(this::work);
  }

  void start() {
    thread.start();
  }

  String initial() {
    return NAME.get();
  }

  String overridden() {
    return SESSION.get();
  }

  void sort(List<String> names) {
    names.sort(ORDER);
  }

  void fire() {
    changes.firePropertyChange("a", 1, 2);
  }

  void chained() {
    both.accept("a");
  }

  void nested() {
    lists.get("a").forEach(Runnable::run);
  }

  void indexed() {
    array[0].run();
  }

  void listed(ExecutorService pool) throws Exception {
    pool.invokeAll(List.of(new Job("a")));
  }

  void added(ExecutorService pool) throws Exception {
    List<Job> jobs = new ArrayList<>();
    jobs.add(new Job("a"));
    pool.invokeAll(jobs);
  }

  void mapped(ExecutorService pool) throws Exception {
    pool.invokeAll(Stream.of("a").map(Job::new).toList());
  }

  /** Asks and drops only. */
  boolean idle() {
    changes.removePropertyChangeListener(audit);
    return thread.isAlive() && changes.hasListeners("a") && thread.getName() != null;
  }
}
