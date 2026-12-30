// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package reactor.core.publisher;

import java.util.function.Consumer;
import java.util.function.Function;
import reactor.core.scheduler.Scheduler;

/** Placeholder for the Reactor class of the same name: only what the app uses. */
public abstract class Flux<T> {
    public final <V> Flux<V> map(Function<? super T, ? extends V> mapper) {
        return null;
    }

    public final Flux<T> doOnNext(Consumer<? super T> next) {
        return null;
    }

    public final Flux<T> publishOn(Scheduler scheduler) {
        return null;
    }

    public final void subscribe(Consumer<? super T> next) {}

    public final void subscribe() {}
}
