// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.grpc.app;

import com.example.orders.api.GetOrderRequest;
import com.example.orders.api.OrderServiceGrpc;
import com.example.orders.api.PlaceOrderRequest;
import io.grpc.ClientInterceptors;
import io.grpc.ManagedChannel;
import io.grpc.ManagedChannelBuilder;

/** Calls the order service over a channel it builds itself. */
public class OrderClient {
    private final OrderServiceGrpc.OrderServiceBlockingStub stub;

    public OrderClient() {
        ManagedChannel channel =
                ManagedChannelBuilder.forTarget("dns:///Orders.Shop.svc:8443").usePlaintext().build();
        this.stub = OrderServiceGrpc.newBlockingStub(ClientInterceptors.intercept(channel, new TracingInterceptor()));
    }

    public String place(String item) {
        PlaceOrderRequest request =
                PlaceOrderRequest.newBuilder().setItem(item).addTags("web").putQuantities(item, 1).build();
        return stub.placeOrder(request).getId();
    }

    public String find(String id) {
        return stub.getOrder(GetOrderRequest.of(id)).getId();
    }
}
