// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ForkJoinTask;
import java.util.concurrent.FutureTask;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RecursiveAction;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.stream.Stream;

/** Gives lambdas to objects of the JDK that run them later, if at all. */
class Later {
  static class Dropping implements Executor {
    public void execute(Runnable task) {}
  }

  static class Job extends RecursiveAction {
    protected void compute() {}
  }

  private final CyclicBarrier barrier = new CyclicBarrier(1, this::work);

  void work() {}

  void started() {
    Thread first = new Thread(() -> work());
    Thread second = new Thread(() -> work());
    second.setDaemon(true);
    second.start();
    first.isAlive();
  }

  void ran() {
    FutureTask<?> task = new FutureTask<>(() -> work(), null);
    task.run();
  }

  void cancelledTask() {
    new FutureTask<>(() -> work(), null).cancel(true);
  }

  Thread returned() {
    return new Thread(() -> work());
  }

  void listed(List<Thread> all) {
    all.add(new Thread(() -> work()));
  }

  void queued() throws InterruptedException {
    LinkedBlockingQueue<Runnable> first = new LinkedBlockingQueue<>();
    LinkedBlockingQueue<Runnable> second = new LinkedBlockingQueue<>();
    first.put(() -> work());
    second.put(() -> work());
    second.take().run();
    first.size();
  }

  void handedOn(Executor executor) {
    List<Runnable> tasks = new ArrayList<>();
    tasks.add(() -> work());
    tasks.forEach(executor::execute);
  }

  void open() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenApply(text -> text + "a").thenAccept(text -> work());
    future.isDone();
  }

  void failed() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    future.exceptionally(e -> "a");
    future.completeExceptionally(new IllegalStateException());
  }

  void failedCode() {
    CompletableFuture.runAsync(() -> { throw new IllegalStateException(); })
        .thenRun(() -> work())
        .exceptionally(e -> null);
    CompletableFuture.runAsync(this::broken).exceptionally(e -> null);
  }

  private void broken() {
    throw new IllegalStateException();
  }

  void completed() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    future.complete("a");
  }

  void completedElsewhere(List<CompletableFuture<String>> all) {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    all.add(future);
  }

  private final CompletableFuture<String> neverDone = new CompletableFuture<>();
  private final CompletableFuture<String> doneLater = new CompletableFuture<>();

  void openField() {
    neverDone.thenApply(text -> text + "a").thenAccept(text -> work());
    neverDone.isDone();
  }

  void doneField() {
    CompletableFuture<String> future = doneLater;
    future.thenRun(() -> work());
  }

  void finish() {
    CompletableFuture<String> future = doneLater;
    future.isDone();
    future.complete("a");
  }

  private CompletableFuture<String> pending() {
    return new CompletableFuture<>();
  }

  void openFromMethod() {
    pending().thenRun(() -> work());
  }

  void recovered(CompletableFuture<String> future) {
    future.thenRun(() -> work()).exceptionally(e -> null);
  }

  void rejected(Executor executor) {
    ThreadPoolExecutor pool =
        new ThreadPoolExecutor(
            1, 1, 1, TimeUnit.SECONDS, new LinkedBlockingQueue<>(), (task, by) -> work());
    pool.execute(() -> work());
  }

  void dropped() {
    Executor executor = new Dropping();
    executor.execute(() -> work());
    CompletableFuture.runAsync(() -> work(), executor);
    CompletableFuture.runAsync(() -> work(), task -> {});
  }

  void awaited() throws Exception {
    barrier.await();
  }

  void forked() {
    fork(new Job());
  }

  private void fork(ForkJoinTask<?> task) {
    task.fork();
  }

  void given() {
    Optional.of("a").orElseGet(() -> text());
    Optional.of("a").map(text -> text()).orElseGet(() -> text());
    Optional.empty().ifPresent(text -> work());
    Objects.requireNonNullElseGet("a", () -> text());
  }

  void maybeGiven(Optional<String> given, String other) {
    given.map(text -> text()).orElseGet(() -> text());
    Optional.ofNullable(other).ifPresent(text -> work());
    Objects.requireNonNullElseGet(other, () -> text());
  }

  void ifFilled(Map<String, String> given) {
    Map<String, String> empty = new HashMap<>();
    empty.computeIfPresent("a", (key, text) -> text());
    Map<String, String> filled = new HashMap<>();
    filled.put("a", "b");
    filled.computeIfPresent("a", (key, text) -> text());
    given.computeIfPresent("a", (key, text) -> text());
  }

  void byName(String name) {
    Map<String, Runnable> steps = new HashMap<>();
    steps.put("a", () -> work());
    steps.put("b", () -> work());
    steps.get("b").run();
    Map<String, Runnable> any = new HashMap<>();
    any.put("a", () -> work());
    any.get(name).run();
  }

  void cancelled(ScheduledExecutorService pool) {
    pool.schedule(() -> work(), 1, TimeUnit.DAYS).cancel(false);
    pool.schedule(() -> work(), 1, TimeUnit.DAYS);
  }

  void afterEnd() {
    ExecutorService pool = Executors.newCachedThreadPool();
    pool.execute(() -> work());
    pool.shutdown();
    pool.execute(() -> work());
  }

  void neverEnded(List<String> all) {
    Stream<String> texts = all.stream().peek(text -> work());
    texts.filter(text -> text.isEmpty());
  }

  static class Steps {
    private final List<Runnable> steps = new ArrayList<>();

    void add(Runnable step) {
      steps.add(step);
    }

    int size() {
      return steps.size();
    }

    void run() {
      steps.forEach(Runnable::run);
    }
  }

  void onlyCounted() {
    Steps steps = new Steps();
    steps.add(() -> work());
    steps.size();
  }

  void countedAndRun() {
    Steps steps = new Steps();
    steps.add(() -> work());
    steps.size();
    steps.run();
  }

  private String text() {
    return "a";
  }

  /** The first job surely runs; of the second it is not known which object it is. */
  void both(boolean other) {
    ForkJoinTask.invokeAll(new Job(), other ? new Job() : new Job());
  }

  void oneOrTheOther(Optional<String> given) {
    given.ifPresentOrElse(text -> work(), () -> text());
  }

  void instead(Optional<String> given) {
    given.or(() -> Optional.of(text())).orElseThrow(() -> new IllegalStateException(text()));
  }
}
