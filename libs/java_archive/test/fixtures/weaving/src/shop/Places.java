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
}
