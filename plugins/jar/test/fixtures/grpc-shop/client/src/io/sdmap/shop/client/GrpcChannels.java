// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;

/** Channels that plain code builds, outside of Spring. */
public final class GrpcChannels {
    private GrpcChannels() {}

    public static ManagedChannel shop() {
        return ManagedChannelBuilder.forTarget("dns:///shop:9090").usePlaintext().build();
    }

    /** The caller decides the target. */
    public static ManagedChannel to(String target) {
        return ManagedChannelBuilder.forTarget(target).usePlaintext().build();
    }

    public static ManagedChannel audit() {
        return ManagedChannelBuilder.forTarget(System.getenv("AUDIT_TARGET")).usePlaintext().build();
    }
}
