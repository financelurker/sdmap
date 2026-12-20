// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.server;

import org.springframework.stereotype.Service;

@Service
public class TariffTable {
    public long priceOf(String item) {
        return item.length() * 100L;
    }
}
