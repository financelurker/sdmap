// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import com.example.orders.api.OrderServiceGrpc;
import net.devh.boot.grpc.client.inject.GrpcClient;
import net.devh.boot.grpc.client.inject.GrpcClientBean;
import org.springframework.boot.autoconfigure.SpringBootApplication;

/** The application; it declares the order stub as a bean on the client "orders". */
@SpringBootApplication
@GrpcClientBean(
        clazz = OrderServiceGrpc.OrderServiceBlockingStub.class,
        beanName = "orderStub",
        client = @GrpcClient("orders"))
public class DevhApplication {}
