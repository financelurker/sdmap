// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.api;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Orders, behind the API chain. */
@RestController
@RequestMapping("/api/orders")
public class OrderApi {
    @GetMapping("/{id}")
    public String order(String id) {
        return id;
    }

    @PostMapping
    public void place() {
    }
}
