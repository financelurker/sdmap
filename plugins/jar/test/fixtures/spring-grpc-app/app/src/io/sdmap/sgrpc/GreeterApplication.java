// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import com.example.orders.api.OrderServiceGrpc;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.grpc.client.ImportGrpcClients;

/** The application; it imports the order stubs on the channel "orders". */
@SpringBootApplication
@ImportGrpcClients(target = "orders", types = OrderServiceGrpc.OrderServiceBlockingStub.class)
public class GreeterApplication {}
