// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.service;

import io.sdmap.aop.audit.Audited;
import org.springframework.stereotype.Service;

/** Orders: two methods the proxy reaches, one private and one final that it does not. */
@Service
public class OrderService {
    @Audited("order placed")
    public String place(String id, int quantity) {
        return internal(id);
    }

    public String find(String id) {
        return id;
    }

    private String internal(String id) {
        return id;
    }

    public final void locked() {
    }
}
