// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package reactor.core.publisher;

import java.util.function.Function;

/** Placeholder for the Reactor class of the same name: only what the app uses. */
public abstract class Mono<T> implements org.reactivestreams.Publisher<T> {
  public static <T> Mono<T> error(Throwable error) {
    return null;
  }

  public final Mono<T> switchIfEmpty(Mono<? extends T> alternate) {
    return null;
  }

  public final <R> Mono<R> flatMap(Function<? super T, ? extends Mono<? extends R>> transformer) {
    return null;
  }

  public final <R> Mono<R> map(Function<? super T, ? extends R> mapper) {
    return null;
  }

  public final <E extends Throwable> Mono<T> onErrorResume(
      Class<E> type, Function<? super E, ? extends Mono<? extends T>> fallback) {
    return null;
  }
}
