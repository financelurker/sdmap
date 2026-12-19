// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.client;

import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration
public class ChannelConfig {
    @Bean
    public ManagedChannel shopChannel() {
        return ManagedChannelBuilder.forTarget("dns:///shop:9090").usePlaintext().build();
    }
}
