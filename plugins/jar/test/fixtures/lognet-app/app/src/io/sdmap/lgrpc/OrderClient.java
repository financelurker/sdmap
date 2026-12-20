// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lgrpc;

import com.example.orders.api.OrderServiceGrpc;
import com.example.orders.api.PlaceOrderRequest;
import io.grpc.ManagedChannelBuilder;
import org.springframework.stereotype.Service;

/** A plain grpc-java client, as LogNet suggests: only the grpc_java analyzer links it. */
@Service
public class OrderClient {
    private final OrderServiceGrpc.OrderServiceBlockingStub stub;

    public OrderClient() {
        this.stub = OrderServiceGrpc.newBlockingStub(
                ManagedChannelBuilder.forTarget("dns:///Orders.Shop.svc:8443").usePlaintext().build());
    }

    public String place(String item) {
        return stub.placeOrder(PlaceOrderRequest.of(item)).getId();
    }
}
