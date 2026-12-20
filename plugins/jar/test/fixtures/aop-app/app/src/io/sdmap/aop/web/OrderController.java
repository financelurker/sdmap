// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** The HTTP API of orders. */
@RestController
public class OrderController {
    @GetMapping("/orders/{id}")
    public String get(String id) {
        return id;
    }

    @GetMapping("/orders")
    public String list() {
        return "";
    }
}
