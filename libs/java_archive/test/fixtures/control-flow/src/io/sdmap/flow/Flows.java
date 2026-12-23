// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.List;
import java.util.function.Supplier;

/** Methods with the shapes of control flow the analysis must read. */
public class Flows {
  private Owner current;
  private int limit;

  /** A straight line of calls and field accesses. */
  public void straight(Owner owner) {
    owner.setName("x");
    current = owner;
    log(owner.getName());
  }

  /** A null check that throws. */
  public Owner find(Owner owner) {
    if (owner == null) {
      throw new NotFound("none");
    }
    return owner;
  }

  /** if/else on a boolean call. */
  public String greet(Owner owner) {
    if (owner.isNew()) {
      return "welcome";
    } else {
      return "hello";
    }
  }

  /** A loop with a comparison of a local and a field. */
  public int count(List<Owner> owners) {
    int total = 0;
    for (int i = 0; i < limit; i++) {
      total += owners.get(i).visits();
    }
    return total;
  }

  /** A switch. */
  public String kind(int code) {
    switch (code) {
      case 1:
      case 2:
        return "small";
      case 10:
        return "large";
      default:
        return "other";
    }
  }

  /** try/catch/finally. */
  public void guarded(Owner owner) {
    try {
      log(owner.getName());
    } catch (IllegalStateException e) {
      log("failed");
    } finally {
      current = null;
    }
  }

  /** A condition computed from arithmetic. */
  public boolean computed(int a, int b) {
    if ((a * b + 3) % 7 == 0) {
      log("seven");
      return true;
    }
    return false;
  }

  /** instanceof. */
  public void check(Object value) {
    if (value instanceof Owner) {
      log("owner");
    }
  }

  /** Arrays of primitives, which have no class name. */
  public int[] arrays(Object value) {
    if (value instanceof int[]) {
      return ((int[]) value).clone();
    }
    return new int[0];
  }

  /** A lambda. */
  public Supplier<String> later(Owner owner) {
    return () -> owner.getName();
  }

  /** Many calls in a row, more than the graph keeps. */
  public void huge() {
    // 520 calls.
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
    log("0"); log("1"); log("2"); log("3"); log("4"); log("5"); log("6"); log("7"); log("8"); log("9");
  }

  private void log(String text) {
    limit = limit + text.length();
  }

  /** A condition on a call with a text argument, whose text never shows. */
  public boolean counted(Owner owner) {
    if (owner.count("secret-status") > 0) {
      log("counted");
      return true;
    }
    return false;
  }

  /** Calls given number constants and a class literal, which show; a text never does. */
  public List<String> constants(List<String> names, int n) {
    pick(names, 4);
    pick(Owner.class, n);
    log("constant");
    with(Owner.class, () -> names);
    return names.subList(1, 2);
  }

  private void with(Class<?> type, Supplier<List<String>> values) {
    limit = limit + 1;
  }

  private void pick(Object value, int count) {
    limit = limit + count;
  }

  /** A method reference on an object, on this, and one that names only the type. */
  public Supplier<String> bound(Owner owner) {
    return owner::getName;
  }

  public java.util.function.Consumer<String> own() {
    return this::log;
  }

  public java.util.function.Function<Owner, String> unbound() {
    return Owner::getName;
  }
}
