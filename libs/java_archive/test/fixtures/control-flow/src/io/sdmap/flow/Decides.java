// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

/** What decides by a constant that a caller may give. */
class Decides {
  enum Mode { FAST, SAFE }

  static final int LIMIT = 3;

  private final String kind;
  Decides next;

  Decides(String kind) {
    this.kind = kind;
  }

  void truth(boolean full) {
    if (full) a(); else b();
  }

  void number(int i) {
    if (i != LIMIT) a();
  }

  void text(String s) {
    if ("x".equals(s)) a();
  }

  void field() {
    if (kind.equals("x")) a();
  }

  void type(Class<?> type) {
    if (type == String.class) a();
  }

  void mode(Mode mode) {
    if (mode.equals(Mode.FAST)) a();
  }

  void cases(int i) {
    switch (i) {
      case 1, 2 -> a();
      case 7 -> b();
      default -> { }
    }
  }

  void texts(String s) {
    switch (s) {
      case "x" -> a();
      default -> b();
    }
  }

  void modes(Mode mode) {
    switch (mode) {
      case SAFE -> a();
      default -> b();
    }
  }

  void always(int i) {
    switch (i) {
      default -> a();
    }
  }

  void less(int i) {
    if (i < LIMIT) a();
  }

  void changed(boolean full) {
    full = ask();
    if (full) a();
  }

  void maybeChanged(int i) {
    if (ask()) i = 2;
    if (i == LIMIT) a();
  }

  void ofAnother() {
    if (next.kind.equals("x")) a();
  }

  boolean ask() {
    return next != null;
  }

  void a() {}

  void b() {}
}
