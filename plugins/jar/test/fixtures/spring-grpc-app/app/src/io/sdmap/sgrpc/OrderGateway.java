// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sgrpc;

import com.example.orders.api.OrderServiceGrpc;
import com.example.orders.api.PlaceOrderRequest;
import org.springframework.stereotype.Service;

/** Calls the order service through the stub that Spring gRPC injects. */
@Service
public class OrderGateway {
    private final OrderServiceGrpc.OrderServiceBlockingStub orders;

    public OrderGateway(OrderServiceGrpc.OrderServiceBlockingStub orders) {
        this.orders = orders;
    }

    public String place(String item) {
        PlaceOrderRequest request = PlaceOrderRequest.newBuilder().setItem(item).build();
        return orders.placeOrder(request).getId();
    }
}
