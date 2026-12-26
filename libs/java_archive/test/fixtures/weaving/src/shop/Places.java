// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop;

/** Methods with advice at a place within them. */
public class Places {
  int field;

  public void beforeCall(String text) {
    Store.save("first");
    target(text, 1, 2L);
    Store.save("last");
  }

  public void onlyCall() {
    target("only", 1, 2L);
  }

  public int aroundCall(int amount) {
    Store.save("first");
    return wrapped(amount) + 1;
  }

  public int fields() {
    field = 2;
    Store.save("between");
    return field;
  }

  public void handler() {
    try {
      Store.save("risky");
    } catch (IllegalArgumentException e) {
      Store.save("handled");
    }
  }

  /** Advice round the execution, and at a call within. */
  public void both() {
    Store.save("first");
    target("both", 1, 2L);
  }

  public void target(String text, int amount, long factor) {}

  public int wrapped(int amount) {
    return amount;
  }

  static int count;

  /** Several advices round one call. */
  public void several() {
    Store.save("first");
    ended();
    Store.save("last");
  }

  public void ended() {}

  public String created() {
    return new StringBuilder("text").toString();
  }

  /** A static field is no step of its own. */
  public void counted() {
    Store.save("first");
    count = 1;
    Store.save("last");
  }

  public void handlers() {
    try {
      Store.save("risky");
    } catch (IllegalStateException e) {
    } catch (UnsupportedOperationException e) {
      Store.save("handled");
    }
    Store.save("last");
  }

  /** One advice round the execution, and at a call and a field within. */
  public void nested() {
    ended();
    count = 2;
    wrapped(3);
  }
}
