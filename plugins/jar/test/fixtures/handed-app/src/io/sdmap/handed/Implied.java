// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.io.IOException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.PrintStream;
import java.io.Serializable;
import java.nio.file.Path;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/** Uses objects in ways that make Java call their methods. */
class Implied {
  static class Log {
    static void act(String name) {
      new java.io.File(name).delete();
    }
  }

  static class Order implements Comparable<Order>, Serializable {
    @Override
    public String toString() {
      Log.act("toString");
      return "order";
    }

    @Override
    public boolean equals(Object other) {
      Log.act("equals");
      return this == other;
    }

    @Override
    public int hashCode() {
      Log.act("hashCode");
      return 1;
    }

    @Override
    public int compareTo(Order other) {
      Log.act("compareTo");
      return 0;
    }

    private void writeObject(ObjectOutputStream out) {
      Log.act("writeObject");
    }

    private void readObject(ObjectInputStream in) {
      Log.act("readObject");
    }
  }

  static class RushOrder extends Order {}

  /** Its methods have no effect. */
  record Item(String name, Order order) {
    @Override
    public String toString() {
      return "item " + name;
    }
  }

  static class Failed extends RuntimeException {
    @Override
    public String getMessage() {
      Log.act("getMessage");
      return "failed";
    }
  }

  static class Other extends RuntimeException {
    @Override
    public String getMessage() {
      Log.act("other");
      return "other";
    }
  }

  static class Base {
    static {
      Log.act("base");
    }
  }

  static class Settings extends Base {
    static final String NAME = Path.of("settings").toString();
    static final int LIMIT = 3;
    static int count;

    static {
      Log.act("settings");
    }

    static void touch() {}

    static void twice() {
      touch();
    }
  }

  static class Special extends Settings {
    static {
      Log.act("special");
    }
  }

  private List<Order> orders;
  private Map<String, Order> named;

  String joined(Order order) {
    return "order " + order;
  }

  void printed(PrintStream out) {
    out.println(named.get("a"));
    out.printf("%s %s", 1, orders.get(0));
  }

  String plain(Item item) {
    return "item " + item;
  }

  boolean known(Set<Order> set, Order order) {
    return set.contains(order);
  }

  void valued(Order order) {
    named.put("a", order);
  }

  boolean listed(Order order) {
    return orders.contains(order);
  }

  void sorted() {
    Collections.sort(orders);
  }

  void tree(Map<Order, String> unknown) {
    Map<RushOrder, String> tree = new TreeMap<>();
    tree.put(new RushOrder(), "a");
  }

  void write(ObjectOutputStream out) throws IOException {
    out.writeObject(new Order());
  }

  Order read(ObjectInputStream in) throws IOException, ClassNotFoundException {
    return (Order) in.readObject();
  }

  String failed(boolean other) {
    if (other) {
      throw new Other();
    }
    try {
      fail();
      return "";
    } catch (RuntimeException e) {
      return e.getMessage();
    }
  }

  private void fail() {
    throw new Failed();
  }

  void uses() {
    Settings.touch();
    new Settings();
  }

  String reads() {
    return Settings.NAME.trim();
  }

  void writes() {
    Settings.count = 1;
  }

  void writesIf(boolean first) {
    if (first) {
      Settings.count = 1;
    }
    Log.act("after");
  }

  /** Runs no static code of `Special`, which only inherits the field. */
  void writesInherited() {
    Special.count = 1;
  }

  int constant() {
    return Settings.LIMIT;
  }
}
