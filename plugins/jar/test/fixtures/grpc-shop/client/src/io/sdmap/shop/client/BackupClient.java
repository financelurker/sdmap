// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.client;

import io.sdmap.shop.api.Basket;
import io.sdmap.shop.api.WarehouseGrpc;

/** A plain client that says itself where its channel goes, through a helper. */
public class BackupClient {
    public String reserve(Basket basket) {
        return WarehouseGrpc.newBlockingStub(GrpcChannels.to("dns:///" + host() + ":9090"))
                .reserve(basket)
                .getId();
    }

    private String host() {
        return "backup";
    }
}
