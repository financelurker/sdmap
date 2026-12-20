// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import net.devh.boot.grpc.server.service.GrpcService;
import org.springframework.context.annotation.Configuration;

/** Registers a service through a `@GrpcService` bean method. */
@Configuration
public class ServicesConfig {
    @GrpcService
    public CollectorService collector() {
        return new CollectorService();
    }
}
