// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** Tasks that something else made and passed in, and pools with code of their own. */
class Pools {
  static final class Pool extends ThreadPoolExecutor {
    Pool() {
      super(1, 1, 1, TimeUnit.SECONDS, new LinkedBlockingQueue<>());
    }

    @Override
    protected void beforeExecute(Thread thread, Runnable task) {
      System.out.println("before");
    }

    @Override
    protected void afterExecute(Runnable task, Throwable error) {
      System.out.println("after");
    }
  }

  static class Job implements Callable<String> {
    @Override
    public String call() {
      return "called";
    }
  }

  static class Work implements Runnable {
    @Override
    public void run() {
      System.out.println("runs");
    }

    void idle() {}
  }

  private final Pool pool;
  private final ExecutorService plain;
  private final Job job;
  private final Work work;

  Pools(Pool pool, ExecutorService plain, Job job, Work work) {
    this.pool = pool;
    this.plain = plain;
    this.job = job;
    this.work = work;
  }

  void own() {
    pool.execute(work);
  }

  void field() {
    plain.submit(job);
  }

  void parameter(Work given) {
    new Thread(given).start();
  }

  int none(Work given) {
    return System.identityHashCode(given);
  }

  int size() {
    return pool.getQueue().size() + pool.getPoolSize();
  }
}
