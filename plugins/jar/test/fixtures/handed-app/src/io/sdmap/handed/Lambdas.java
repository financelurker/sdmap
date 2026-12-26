// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import java.util.stream.Stream;

/** Makes lambdas that run later, elsewhere or not at all. */
class Lambdas {
  interface Result {
    void fold(Runnable ok, Runnable error);
  }

  static final class Ok implements Result {
    public void fold(Runnable ok, Runnable error) {
      ok.run();
    }
  }

  static final class Box {
    private final Runnable content;

    Box(Runnable content) {
      this.content = content;
    }

    Runnable content() {
      return content;
    }
  }

  private final List<Runnable> steps = new ArrayList<>();
  private final List<Runnable> unread = new ArrayList<>();
  private final List<Runnable> shared;
  protected final List<Runnable> inherited = new ArrayList<>();
  private Runnable last;
  private Box box;

  Lambdas(List<Runnable> shared) {
    this.shared = shared;
  }

  void work() {}

  void other() {}

  void text(int number, String text) {}

  void calledLater() {
    Runnable r = this::work;
    other();
    r.run();
  }

  void capturing(int number) {
    Consumer<String> c = text -> text(number, text);
    c.accept("a");
  }

  void either(boolean first) {
    Runnable r = first ? () -> work() : () -> other();
    r.run();
  }

  void folded() {
    new Ok().fold(() -> work(), () -> other());
  }

  void stored() {
    steps.add(() -> work());
    last = () -> other();
  }

  void storedAndRun() {
    steps.add(() -> work());
    steps.forEach(Runnable::run);
  }

  void boxed() {
    new Box(() -> work()).content().run();
  }

  void keptInBox() {
    box = new Box(() -> work());
  }

  void addedAndNeverRead() {
    unread.add(() -> work());
  }

  void addedToShared() {
    shared.add(() -> work());
  }

  void addedForSubclass() {
    inherited.add(() -> work());
  }

  void foldedByAny(Result result) {
    result.fold(null, () -> work());
  }

  void neverRun() {
    Runnable r = () -> work();
    r.hashCode();
  }

  void all(Runnable... tasks) {
    for (Runnable task : tasks) {
      task.run();
    }
  }

  void inArray() {
    all(() -> work(), () -> other());
  }

  void lazy(List<String> names) {
    Stream<String> texts = names.stream().map(name -> name.trim() + steps.size());
    other();
    texts.forEach(text -> work());
  }

  void lazyAndNeverRead(List<String> names) {
    names.stream().map(name -> name.trim() + steps.size());
  }
}
