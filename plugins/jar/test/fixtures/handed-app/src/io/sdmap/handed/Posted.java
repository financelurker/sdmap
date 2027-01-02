// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.beans.PropertyChangeEvent;
import java.beans.PropertyChangeListener;
import java.beans.PropertyChangeSupport;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.Executor;
import java.util.function.Consumer;
import org.apache.openjpa.enhance.PersistenceCapable;
import org.apache.openjpa.enhance.StateManager;

/** One class registers code with another, which runs it later. */
class Posted {
  interface Registry {
    void add(Consumer<String> to);
  }

  abstract static class Base {
    protected final List<Consumer<String>> all = new ArrayList<>();

    public void add(Consumer<String> to) {
      keep(to);
    }

    private void keep(Consumer<String> to) {
      all.add(to);
    }
  }

  static class Bus extends Base implements Registry {
    final PropertyChangeSupport changes = new PropertyChangeSupport(this);

    void fire(String text) {
      for (Consumer<String> one : all) one.accept(text);
    }

    void changed() {
      changes.firePropertyChange("a", 1, 2);
    }
  }

  static class Later {
    private final List<Consumer<String>> all = new ArrayList<>();

    @SafeVarargs
    final void add(Consumer<String>... to) {
      Collections.addAll(all, to);
    }

    void fire(Executor pool, String text) {
      for (Consumer<String> one : all) pool.execute(() -> one.accept(text));
    }
  }

  record Entry(String name, Consumer<String> to) {}

  static class Named {
    private final List<Entry> entries = new ArrayList<>();
    private Consumer<String> safe;
    private Consumer<String> other;

    void add(String name, Consumer<String> to) {
      entries.add(new Entry(name, to));
    }

    void set(Consumer<String> to) {
      safe = text -> to.accept(text.trim());
    }

    void or(Consumer<String> to) {
      other = to;
    }

    void any(String text) {
      other.accept(text);
    }

    /** Keeps nothing. */
    void put(Consumer<String> to) {
      if (to == null) throw new IllegalArgumentException();
    }

    void fire(String text) {
      for (Entry entry : entries) entry.to().accept(text);
    }

    void trimmed(String text) {
      safe.accept(text);
    }
  }

  static class Audit implements Consumer<String> {
    Audit(Bus bus) {
      bus.add(this);
    }

    public void accept(String text) {}
  }

  static class Changes implements PropertyChangeListener {
    public void propertyChange(PropertyChangeEvent event) {}
  }

  /** Registers each object at a field of its own, and names it to a library in a setter. */
  abstract static class Row implements PropertyChangeListener, PersistenceCapable {
    protected final PropertyChangeSupport changes = new PropertyChangeSupport(this);
    protected StateManager state;

    static void watch(Row row) {
      row.changes.addPropertyChangeListener(row);
    }

    static void name(Row row, String name) {
      row.state.settingStringField(row, 0, name);
    }

    void changed() {
      changes.firePropertyChange("a", 1, 2);
    }

    boolean dirty() {
      return state.isDirty();
    }
  }

  static class Order extends Row {
    Order() {
      watch(this);
      name(this, "order");
    }

    void placed() {
      changes.firePropertyChange("placed", 1, 2);
    }

    public void propertyChange(PropertyChangeEvent event) {}

    public void pcReplaceField(int field) {}
  }

  static class Rush extends Order {
    void hurried() {
      changes.firePropertyChange("hurried", 1, 2);
    }
  }

  static class Invoice extends Row {
    Invoice() {
      watch(this);
      name(this, "invoice");
    }

    public void propertyChange(PropertyChangeEvent event) {}

    public void pcReplaceField(int field) {}
  }

  private final Queue<Consumer<String>> ready = new ArrayDeque<>();
  private final Registry registry = new Bus();
  private final Bus bus = new Bus();
  private final Later later = new Later();
  private final Named named = new Named();
  private final Audit audit = new Audit(bus);

  void register() {
    registry.add(this::first);
    later.add(this::second);
    named.add("a", audit);
    named.set(this::third);
    named.or(this::first);
    named.or(ready.poll());
    named.put(this::never);
    bus.changes.addPropertyChangeListener(new Changes());
  }

  void first(String text) {}

  void second(String text) {}

  void third(String text) {}

  void never(String text) {}
}
