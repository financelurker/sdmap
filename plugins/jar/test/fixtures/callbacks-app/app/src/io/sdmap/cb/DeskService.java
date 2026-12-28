// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Changes orders without a save: every method is transactional. */
@Service
@Transactional
public class DeskService {
    private final OrderRepository orders;

    public DeskService(OrderRepository orders) {
        this.orders = orders;
    }

    public void close(long id) {
        orders.findById(id).orElseThrow().setStatus("closed");
    }

    public void reopen(long id) {
        orders.findById(id).orElseThrow().setStatus("new");
    }
}
