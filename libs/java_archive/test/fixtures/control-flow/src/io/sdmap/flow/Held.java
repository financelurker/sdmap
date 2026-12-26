// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;

/** Objects in collections and fields that only the code here fills. */
class Held {
  private static final Object SINGLE = new Owner();
  private static final Object EITHER = SINGLE != null ? new Owner() : new NotFound("x");
  static final Object GIVEN = System.getProperty("x");
  static Object open = new Owner();

  private final Map<String, Object> byName = new HashMap<>();
  private final List<Object> filled = new ArrayList<>();
  private final List<Object> shown = new ArrayList<>();
  private final List<Object> unknown = new ArrayList<>();

  Held(Object other) {
    byName.put("a", new Owner());
    shown.add(new Owner());
    unknown.add(other);
  }

  void fill() {
    filled.add(new Owner());
    filled.add(new NotFound("x"));
  }

  List<Object> show() {
    return shown;
  }

  Object fromField() {
    return filled.get(0);
  }

  Object fromMap() {
    return byName.get("a");
  }

  Object fromShown() {
    return shown.get(0);
  }

  Object fromUnknown() {
    return unknown.get(0);
  }

  Object list() {
    List<Object> list = new ArrayList<>();
    list.add(new Owner());
    list.addAll(List.of(new NotFound("x")));
    return list.get(0);
  }

  Object handedOn() {
    List<Object> list = new ArrayList<>();
    list.add(new Owner());
    other(list);
    return list.get(0);
  }

  Object addedByLibrary(Object other) {
    List<Object> list = new ArrayList<>();
    list.add(new Owner());
    Collections.addAll(list, other);
    return list.get(0);
  }

  Object throughView(Object other) {
    List<Object> list = new ArrayList<>();
    list.add(new Owner());
    list.listIterator().add(other);
    return list.get(0);
  }

  Object lostInCatch() {
    List<Object> list = new ArrayList<>();
    try {
      list.add(new Owner());
    } catch (IllegalStateException e) {
      other(list);
    }
    return list.get(0);
  }

  Object sized(boolean large) {
    List<Object> list = new ArrayList<>(large ? 100 : 10);
    list.add(new Owner());
    return list.get(0);
  }

  Object made() {
    Map<String, Object> made = new HashMap<>();
    return made.computeIfAbsent("a", NotFound::new);
  }

  Object reference() {
    return new AtomicReference<Object>(new Owner()).get();
  }

  Object later() {
    return CompletableFuture.supplyAsync(() -> new Owner()).join();
  }

  Object supplied() {
    Supplier<Object> supplier = Owner::new;
    return supplier.get();
  }

  Object checked() {
    return Objects.requireNonNull(SINGLE);
  }

  Object array() {
    Object[] all = {new Owner(), new NotFound("x")};
    for (Object one : all) if (one != null) return one;
    return null;
  }

  Object changedArray(Object other) {
    Object[] all = {new Owner()};
    all[0] = other;
    return all[0];
  }

  Object handedArray() {
    Object[] all = {new Owner()};
    List.of(all);
    return all[0];
  }

  void other(List<Object> list) {
    list.add("x");
  }
}
