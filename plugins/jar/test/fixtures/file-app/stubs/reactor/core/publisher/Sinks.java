// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package reactor.core.publisher;

/** Placeholder for the Reactor class of the same name: only what the app uses. */
public abstract class Sinks {
    public static ManySpec many() {
        return null;
    }

    public interface ManySpec {
        MulticastSpec multicast();
    }

    public interface MulticastSpec {
        <T> Many<T> onBackpressureBuffer();
    }

    public enum EmitResult { OK }

    public interface Many<T> {
        EmitResult tryEmitNext(T t);

        Flux<T> asFlux();
    }
}
