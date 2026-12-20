// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients.spring;

import io.sdmap.grpc.greeter.GreeterGrpc;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.grpc.client.ImportGrpcClients;

/** Imports the greeter's future stubs on the channel "greeter" (Spring Boot's channel.<name>.target). */
@SpringBootApplication
@ImportGrpcClients(target = "greeter", types = GreeterGrpc.GreeterFutureStub.class)
public class ClientApplication {}
