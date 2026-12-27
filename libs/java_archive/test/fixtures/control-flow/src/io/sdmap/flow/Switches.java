// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.concurrent.TimeUnit;

/** Switches and conditions that javac takes apart. */
class Switches {
  enum Color { RED, GREEN, BLUE }

  sealed interface Shape permits Circle, Square, Pair {}

  record Circle(int radius) implements Shape {}

  record Square(int side) implements Shape {}

  record Pair(Shape left, Shape right) implements Shape {}

  void text(String s) {
    switch (s) {
      case "Aa": a(); break;
      case "BB": case "three": b(); break;
      default: c();
    }
  }

  void textOfChoice(String s) {
    switch (p() ? s : "x") {
      case "x" -> a();
      default -> b();
    }
  }

  void enumOfJdk(TimeUnit unit) {
    switch (unit) {
      case SECONDS, DAYS -> a();
      default -> b();
    }
  }

  int enumOfThisFile(Color color) {
    return switch (color) {
      case RED -> 1;
      case GREEN -> { a(); yield 2; }
      case BLUE -> 3;
    };
  }

  void ordinalOfJdk(TimeUnit unit) {
    switch (unit.ordinal()) {
      case 0 -> a();
      default -> b();
    }
  }

  void types(Shape shape) {
    switch (shape) {
      case Circle c -> a();
      case Square s when s.side() > 1 -> b();
      case Square s -> c();
      case Pair(Shape l, Shape r) -> a();
    }
  }

  void constants(Object o) {
    switch (o) {
      case null -> a();
      case String s -> b();
      default -> c();
    }
  }

  void enumOrNull(Color color) {
    switch (color) {
      case null -> a();
      case GREEN -> b();
      default -> c();
    }
  }

  void character(char c) {
    switch (c) {
      case 'a': a(); break;
      case '\'': b();
    }
  }

  boolean values() {
    boolean x = p() && q();
    return !x;
  }

  boolean compared(int m) { return m > 3; }

  int number(int m) { return m > 3 ? 1 : 0; }

  boolean combined(int m) { return m > 3 && m < 7; }

  void eager(int m) {
    if (!(p() & q())) a();
    if ((m & 4) != 0) b();
  }

  void ownError(Color color) {
    switch (color) {
      case RED -> a();
      default -> throw new IllegalStateException();
    }
  }

  boolean p() { return true; }
  boolean q() { return false; }
  void a() {}
  void b() {}
  void c() {}

  void textWithDefaultWithin(String s) {
    switch (s) {
      case "x": a(); break;
      default: b(); break;
      case "y": c();
    }
  }

  void gap(int n) {
    switch (n) {
      case 1: a(); break;
      case 3: b(); break;
      default: c();
    }
  }

  void gapOfThisFile(Color color) {
    switch (color) {
      case RED: a(); break;
      case GREEN: b(); break;
      default: c();
    }
  }
}
