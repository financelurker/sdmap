// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package reactor.core.publisher;

import java.util.concurrent.Callable;
import java.util.function.Consumer;
import java.util.function.Function;

/** Placeholder for the Reactor class of the same name: only what the app uses. */
public abstract class Mono<T> {
    public static <T> Mono<T> just(T value) {
        return null;
    }

    public static <T> Mono<T> fromCallable(Callable<? extends T> supplier) {
        return null;
    }

    public final <R> Mono<R> map(Function<? super T, ? extends R> mapper) {
        return null;
    }

    public final <R> Mono<R> flatMap(Function<? super T, ? extends Mono<? extends R>> mapper) {
        return null;
    }

    public final Mono<T> doOnNext(Consumer<? super T> next) {
        return null;
    }

    public final Mono<T> onErrorResume(Function<? super Throwable, ? extends Mono<? extends T>> f) {
        return null;
    }

    public final <V> Mono<V> then(Mono<V> other) {
        return null;
    }

    public final void subscribe() {}

    public T block() {
        return null;
    }
}
