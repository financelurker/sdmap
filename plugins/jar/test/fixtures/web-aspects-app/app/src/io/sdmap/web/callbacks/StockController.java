// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import java.util.List;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** What it returns is written as JSON. */
@RestController
@RequestMapping("/api/stock")
public class StockController {
    @GetMapping("/new")
    public Stock create() {
        return new Stock();
    }

    @GetMapping
    public List<Stock> all(@RequestParam("level") Level level) {
        return List.of();
    }
}
