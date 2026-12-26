// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop;

import java.util.List;

/** Methods whose execution aspects surround. */
public class Orders {
  private int total = 3;

  public Orders(String name) {
    Store.save(name);
  }

  public void before() {
    Store.save("before");
  }

  /** Several ways out, a loop, a switch and a catch, with after advice. */
  public int after(List<String> lines, int limit) {
    int sum = 0;
    for (String line : lines) {
      if (sum > limit) {
        return sum;
      }
      try {
        sum += Store.count(line);
      } catch (IllegalStateException e) {
        Store.save("failed");
        continue;
      }
      switch (sum) {
        case 1:
          Store.save("one");
          break;
        case 2:
          return 2;
        default:
          Store.save("many");
      }
    }
    return sum + total;
  }

  /** Round advice that takes primitive values and gives one back. */
  public long around(int amount, long factor, String text) {
    if (amount > 10) {
      Store.save(text);
      return amount * factor;
    }
    return Store.count(text);
  }

  /** Advice of four aspects. */
  public String layers(String text) {
    Store.save("layers");
    return text.trim();
  }

  public static void shared() {
    Store.save("shared");
  }

  public void inClosure() {
    Runnable later = () -> Store.save("later");
    later.run();
  }

  public void tested() {
    Store.save("tested");
  }

  @Audited
  public void audited() {
    Store.save("audited");
  }

  public void outer() {
    Store.save("outer");
    inFlow();
  }

  public void inFlow() {
    Store.save("inFlow");
  }

  private void hidden() {
    Store.save("hidden");
  }

  public void callsHidden() {
    hidden();
  }

  /** The author's own, not the compiler's. */
  public static Orders aspectOf() {
    Store.save("own aspectOf");
    return new Orders("own");
  }

  public void untouched() {
    Store.save("untouched");
  }
}
