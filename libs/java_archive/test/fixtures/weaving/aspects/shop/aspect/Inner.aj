// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

/** An aspect in the language of AspectJ. */
public aspect Inner {
  pointcut layers(String text) : execution(String shop.Orders.layers(String)) && args(text);

  String around(String text) : layers(text) {
    shop.Store.save("inner");
    return proceed(text.trim());
  }

  before() : execution(void shop.Orders.before()) {
    shop.Store.save("aj");
  }

  /** A method that the aspect declares for the class. */
  public void shop.Orders.declared() {
    shop.Store.save("declared");
  }
}
