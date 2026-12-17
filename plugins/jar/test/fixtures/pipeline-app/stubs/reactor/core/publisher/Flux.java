// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package reactor.core.publisher;

import java.util.List;
import java.util.function.Function;
import java.util.function.Predicate;
import org.reactivestreams.Publisher;

/** Placeholder for the Reactor class of the same name: only what the app uses. */
public abstract class Flux<T> implements Publisher<T> {
  public final <R> Flux<R> flatMap(
      Function<? super T, ? extends Publisher<? extends R>> mapper, int concurrency) {
    return null;
  }

  public final Flux<T> filter(Predicate<? super T> p) {
    return null;
  }

  public final Flux<List<T>> buffer(int maxSize) {
    return null;
  }

  public final <V> Flux<V> concatMap(Function<? super T, ? extends Publisher<? extends V>> mapper) {
    return null;
  }

  public final Mono<Void> then() {
    return null;
  }
}
