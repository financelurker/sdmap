// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;
import io.sdmap.shop.api.WarehouseGrpc;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

@Configuration
public class ChannelConfig {
    @Value("${shop.grpc.legacy-target:dns:///legacy:9090}")
    private String legacyTarget;

    @Bean
    public ManagedChannel shopChannel(@Value("${shop.grpc.target}") String target) {
        return ManagedChannelBuilder.forTarget(target).usePlaintext().build();
    }

    @Bean
    public ManagedChannel legacyChannel() {
        return ManagedChannelBuilder.forTarget(legacyTarget).usePlaintext().build();
    }

    @Bean
    public ManagedChannel stockChannel() {
        return ManagedChannelBuilder.forTarget(System.getenv("STOCK_TARGET")).usePlaintext().build();
    }

    @Bean
    public ManagedChannel reportChannel() {
        return ManagedChannelBuilder.forTarget(reportTarget()).usePlaintext().build();
    }

    private String reportTarget() {
        return "dns:///reports:9090";
    }

    @Bean
    public WarehouseGrpc.WarehouseBlockingStub warehouseStub(ManagedChannel shopChannel) {
        return WarehouseGrpc.newBlockingStub(shopChannel);
    }
}
