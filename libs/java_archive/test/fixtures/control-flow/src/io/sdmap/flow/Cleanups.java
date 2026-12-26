// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

/** Code that javac copies to each way out of a try. */
class Cleanups {
  static class Resource implements AutoCloseable {
    public void close() {}
  }

  void simple() {
    try { a(); } finally { b(); }
    c();
  }

  void caught() {
    try { a(); } catch (IllegalStateException e) { b(); } finally { c(); }
  }

  int returned() {
    try {
      if (p()) return 1;
      a();
    } finally {
      for (int i = 0; i < 3; i++) if (p()) b(); else c();
    }
    return 2;
  }

  void nested() {
    try { try { a(); } finally { b(); } } finally { c(); }
  }

  void resource() {
    try (Resource r = new Resource()) { a(); }
  }

  void perhaps() {
    try (Resource r = p() ? null : new Resource()) { a(); }
  }

  void opened() {
    try (Resource r = open(); Resource s = open()) {
      if (p()) return;
      a();
    }
  }

  void checked() {
    Resource r = open();
    try { a(); } finally { if (r != null) r.close(); }
  }

  void rethrown() {
    try { a(); } catch (Throwable t) { b(); throw t; }
    b();
  }

  void locked() {
    synchronized (this) { a(); }
  }

  Resource open() { return null; }
  boolean p() { return true; }
  void a() {}
  void b() {}
  void c() {}
}
