// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files;

import java.io.IOException;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import reactor.core.publisher.Flux;
import reactor.core.publisher.Sinks;
import reactor.core.scheduler.Scheduler;

/** Sinks of Reactor, and what works with their elements. */
class Sinking {
    final Sinks.Many<String> one = Sinks.many().multicast().onBackpressureBuffer();
    final Sinks.Many<String> chain = Sinks.many().multicast().onBackpressureBuffer();
    final Sinks.Many<String> late = Sinks.many().multicast().onBackpressureBuffer();
    final Sinks.Many<String> cold = Sinks.many().multicast().onBackpressureBuffer();
    final Sinks.Many<String> given = Sinks.many().multicast().onBackpressureBuffer();
    final BlockingQueue<String> jobs = new LinkedBlockingQueue<>();

    void start(Scheduler other) throws IOException {
        Queues.write("/sinks/start.txt", "x");
        one.asFlux().subscribe(this::first);
        chain.asFlux().map(s -> s + "x").doOnNext(this::first).subscribe();
        late.asFlux().publishOn(other).subscribe(this::first);
        // Nothing subscribes to this one.
        cold.asFlux().doOnNext(this::first);
    }

    /** Whoever gets it may subscribe. */
    Flux<String> given() {
        return given.asFlux().doOnNext(this::first);
    }

    void work() throws InterruptedException {
        first(jobs.take());
    }

    void first(String s) {}
}

/** Uses the fields of another object, one of which it has, too. */
class Sinker {
    private final Sinking sinking;
    private final BlockingQueue<String> jobs = new LinkedBlockingQueue<>();

    Sinker(Sinking sinking) {
        this.sinking = sinking;
    }

    void one() {
        sinking.one.tryEmitNext("a");
    }

    void others() {
        sinking.chain.tryEmitNext("a");
        sinking.late.tryEmitNext("a");
        sinking.cold.tryEmitNext("a");
        sinking.given.tryEmitNext("a");
    }

    void job() {
        sinking.jobs.add("a");
    }

    void own() {
        jobs.add("a");
    }

    void take() throws InterruptedException {
        jobs.take();
    }
}
