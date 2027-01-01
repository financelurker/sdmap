// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.flow;

/** Methods whose flow goes on in a handler, or ends at a call. */
class Endings {
  static class Own extends IllegalStateException {}

  static class Base {
    void go() {
      throw new UnsupportedOperationException();
    }

    void stop() {
      throw new UnsupportedOperationException();
    }
  }

  static class Sub extends Base {
    @Override
    void go() {}
  }

  boolean p() {
    return true;
  }

  void a() {}

  void b() {}

  void c() {}

  static void fail() {
    throw new Own();
  }

  static void failLater() {
    fail();
  }

  static void quit() {
    System.exit(1);
  }

  static RuntimeException wrap() {
    return new IllegalArgumentException();
  }

  void caught() {
    try {
      if (p()) throw new Own();
      a();
    } catch (RuntimeException e) {
      b();
    }
    c();
  }

  void outer() {
    try {
      try {
        if (p()) throw new Own();
        a();
      } catch (IllegalArgumentException e) {
        b();
      }
    } catch (IllegalStateException e) {
      c();
    }
  }

  void missed() {
    try {
      if (p()) throw new Own();
      a();
    } catch (IllegalArgumentException e) {
      b();
    }
  }

  void perhaps() {
    try {
      if (p()) throw wrap();
      a();
    } catch (IllegalArgumentException e) {
      b();
    }
  }

  void twice() {
    try {
      if (p()) throw new Own();
      if (p()) throw new IllegalStateException();
      a();
    } catch (IllegalStateException e) {
      b();
    }
  }

  void exits() {
    if (p()) System.exit(1);
    a();
  }

  void quits() {
    a();
    quit();
    b();
  }

  void fails() {
    a();
    failLater();
    b();
  }

  void failsCaught() {
    try {
      failLater();
      a();
    } catch (IllegalStateException e) {
      b();
    }
  }

  void dispatched(Base base) {
    base.go();
    a();
  }

  void stopped(Base base) {
    base.stop();
    a();
  }

  void loops() {
    while (true) {
      a();
    }
  }

  void afterLoop() {
    loops();
    b();
  }

  void ignored() {
    try {
      if (p()) throw new Own();
      a();
    } catch (Own e) {
      // nothing to do
    } catch (RuntimeException e) {
      b();
    }
    c();
  }

  void waits() {
    try {
      a();
    } catch (Own e) {
      while (true) {
        b();
      }
    }
  }

  static class Checked extends Own {
    Checked(String text) {
      if (text.isEmpty()) throw new UnsupportedOperationException();
    }
  }

  void otherType() {
    try {
      throw new Own();
    } catch (IllegalArgumentException e) {
      a();
    } catch (Own e) {
      b();
    }
  }

  void whileCreated() {
    try {
      throw new Checked("");
    } catch (UnsupportedOperationException e) {
      a();
    } catch (Own e) {
      b();
    }
  }

  void byCode(String text) {
    try {
      if (text.isEmpty()) throw new Own();
    } catch (NullPointerException e) {
      a();
    } catch (Own e) {
      b();
    }
  }

  void parsed(String text) {
    try {
      new java.net.URI(text);
    } catch (java.net.URISyntaxException e) {
      a();
    }
  }

  void shadowed() {
    try {
      a();
    } catch (RuntimeException e) {
      b();
    } catch (Error e) {
      c();
    }
  }

  void given(int number) {
    use(number, number());
  }

  int number() {
    throw new Own();
  }

  void use(int a, int b) {}

  void instance() {
    Object base = new Sub();
    if (base instanceof Base) a();
    else b();
    if (base instanceof Runnable) b();
    c();
  }

  // The task always throws, so only the handler runs.
  void failedTask(java.util.concurrent.ExecutorService pool) {
    var task = pool.submit(() -> number());
    try {
      task.get();
      a();
    } catch (java.util.concurrent.ExecutionException | InterruptedException e) {
      b();
    }
  }

  void workingTask(java.util.concurrent.ExecutorService pool) {
    var task = pool.submit(() -> a());
    try {
      task.get();
      a();
    } catch (java.util.concurrent.ExecutionException | InterruptedException e) {
      b();
    }
  }

  // Something else gives the future its result.
  void completedByHand() {
    var future = java.util.concurrent.CompletableFuture.supplyAsync(() -> number());
    future.complete(1);
    future.join();
    a();
  }

  void anyInstance(Object base) {
    if (base instanceof Base) a();
    else b();
  }
}
