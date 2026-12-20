// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** Pages: one for any name, which earlier rules may meet, and a report behind a regex rule. */
@RestController
public class PageController {
    @GetMapping("/{page}")
    public String page(String page) {
        return page;
    }

    @GetMapping("/internal/report")
    public String report() {
        return "";
    }
}
