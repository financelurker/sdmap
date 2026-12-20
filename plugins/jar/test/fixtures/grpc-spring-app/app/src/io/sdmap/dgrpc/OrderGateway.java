// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dgrpc;

import com.example.orders.api.OrderServiceGrpc;
import com.example.orders.api.PlaceOrderRequest;
import org.springframework.stereotype.Service;

/** Calls the order service through the stub bean that `@GrpcClientBean` declares. */
@Service
public class OrderGateway {
    private final OrderServiceGrpc.OrderServiceBlockingStub orders;

    public OrderGateway(OrderServiceGrpc.OrderServiceBlockingStub orders) {
        this.orders = orders;
    }

    public String place(String item) {
        return orders.placeOrder(PlaceOrderRequest.of(item)).getId();
    }
}
