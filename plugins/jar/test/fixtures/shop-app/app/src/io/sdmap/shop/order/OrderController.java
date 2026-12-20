// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Orders over HTTP. */
@RestController
@RequestMapping("/orders")
public class OrderController {
    @GetMapping("/{id}")
    public String show(@PathVariable long id) {
        return "order " + id;
    }

    @PostMapping
    public String create() {
        return "created";
    }

    @DeleteMapping("/{id}")
    public void cancel(@PathVariable long id) {}
}
