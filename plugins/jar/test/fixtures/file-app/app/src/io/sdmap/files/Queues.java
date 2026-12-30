// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.SynchronousQueue;

/** Queues over which threads hand objects to each other, and some that are none. */
class Queues {
    static final BlockingQueue<String> waiting = new LinkedBlockingQueue<>();

    void place(String order) throws InterruptedException {
        waiting.put(order);
    }

    static void write(String file, String text) throws IOException {
        Files.writeString(Path.of(file), text);
    }
}

/** What it does before the loop belongs to no order. */
class Packer implements Runnable {
    @Override
    public void run() {
        try {
            Files.writeString(Path.of("/queues/begin.txt"), "x");
            prepare();
            while (true) {
                pack(Queues.waiting.take());
            }
        } catch (IOException | InterruptedException e) {
            failed();
        }
    }

    private void prepare() throws IOException {
        Files.writeString(Path.of("/queues/prepared.txt"), "x");
    }

    private void pack(String order) throws IOException {
        Files.writeString(Path.of("/queues/packed.txt"), order);
    }

    private void failed() {}
}

/** The kinds of queues and the ways to take from them. */
class Kinds {
    private final BlockingQueue<String> drained = new LinkedBlockingQueue<>();
    private final Queue<String> polled = new ConcurrentLinkedQueue<>();
    private final Deque<String> deque = new ConcurrentLinkedDeque<>();
    private final BlockingQueue<String> helped = new LinkedBlockingQueue<>();
    private final LinkedBlockingQueue<String> inLambda = new LinkedBlockingQueue<>();

    void fill(String s) {
        drained.offer(s);
        polled.add(s);
        deque.addLast(s);
        helped.add(s);
        inLambda.add(s);
    }

    void drain() {
        List<String> all = new ArrayList<>();
        drained.drainTo(all);
        all.forEach(this::use);
    }

    void poll() {
        String s;
        while ((s = polled.poll()) != null) {
            use(s);
        }
    }

    void first() {
        use(deque.pollFirst());
    }

    private String next() throws InterruptedException {
        return helped.take();
    }

    void help() throws InterruptedException {
        use(next());
    }

    Runnable lambda() {
        return () -> use(inLambda.poll());
    }

    private void use(String s) {}
}

/** Two queues that the same class sends on, and one that two threads take from. */
class Several {
    private final BlockingQueue<String> red = new LinkedBlockingQueue<>();
    private final BlockingQueue<String> blue = new ArrayBlockingQueue<>(9);
    private final BlockingQueue<String> shared = new LinkedBlockingQueue<>();
    final Sender toRed = new Sender(red);
    final Sender toBlue = new Sender(blue);

    void takeRed() throws InterruptedException {
        red.take();
    }

    void takeBlue() throws InterruptedException {
        blue.take();
    }

    void share() {
        shared.add("x");
    }

    void one() throws InterruptedException {
        shared.take();
    }

    void other() throws InterruptedException {
        shared.take();
    }
}

class Sender {
    private final BlockingQueue<String> out;

    Sender(BlockingQueue<String> out) {
        this.out = out;
    }

    void send(String s) throws InterruptedException {
        out.put(s);
    }
}

/** A caller that waits for the answer in a queue of its own. */
class Asking {
    record Job(String question, SynchronousQueue<String> back) {}

    private final BlockingQueue<Job> jobs = new LinkedBlockingQueue<>();

    String ask() throws InterruptedException {
        SynchronousQueue<String> back = new SynchronousQueue<>();
        jobs.put(new Job("x", back));
        return back.take();
    }

    void answer() throws InterruptedException {
        Job job = jobs.take();
        job.back().put(job.question());
    }
}

/** What fails goes back into the queue. */
class Retrying {
    private final BlockingQueue<String> work = new LinkedBlockingQueue<>();

    void add(String s) {
        work.add(s);
    }

    void run() throws InterruptedException {
        String s = work.take();
        try {
            Queues.write("/queues/retried.txt", s);
        } catch (IOException e) {
            work.put(s);
        }
    }
}

/** Queues that hand nothing over: a pool, one within a method, one for a single thread, tasks. */
class NoQueues {
    private final BlockingQueue<StringBuilder> pool = new LinkedBlockingQueue<>();
    private final Deque<String> stack = new ArrayDeque<>();
    private final BlockingQueue<Runnable> tasks = new LinkedBlockingQueue<>();

    NoQueues() {
        pool.add(new StringBuilder());
    }

    private StringBuilder borrow() throws InterruptedException {
        return pool.take();
    }

    private void giveBack(StringBuilder b) {
        pool.offer(b);
    }

    void pooled() throws InterruptedException {
        StringBuilder b = borrow();
        giveBack(b);
    }

    void local() throws InterruptedException {
        BlockingQueue<String> own = new LinkedBlockingQueue<>();
        own.put("x");
        own.take();
    }

    void push() {
        stack.push("x");
    }

    void pop() {
        stack.pop();
    }

    void later() {
        tasks.add(() -> push());
    }

    void work() throws InterruptedException {
        tasks.take().run();
    }
}

/** More queues than are followed to one place. */
class Many {
    final BlockingQueue<String> q1 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q2 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q3 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q4 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q5 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q6 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q7 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q8 = new LinkedBlockingQueue<>();
    final BlockingQueue<String> q9 = new LinkedBlockingQueue<>();

    void fill(int i) {
        put(i == 1 ? q1 : i == 2 ? q2 : i == 3 ? q3 : i == 4 ? q4 : q5);
        put(i == 6 ? q6 : i == 7 ? q7 : i == 8 ? q8 : q9);
    }

    private void put(BlockingQueue<String> queue) {
        queue.add("x");
    }

    void take() throws InterruptedException {
        q1.take();
    }
}
