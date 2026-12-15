// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.grpc.stub;

/** Placeholder with the real name. */
public interface StreamObserver<V> {
    void onNext(V value);

    void onError(Throwable t);

    void onCompleted();
}
