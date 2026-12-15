// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.grpc.client;

import io.grpc.ManagedChannel;

/** Placeholder with the real name. */
public interface GrpcChannelFactory {
    ManagedChannel createChannel(String target);
}
