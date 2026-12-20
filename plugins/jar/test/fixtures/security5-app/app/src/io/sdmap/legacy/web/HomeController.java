// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.legacy.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** The open home page and a profile for any signed-in user. */
@RestController
public class HomeController {
    @GetMapping("/home")
    public String home() {
        return "";
    }

    @GetMapping("/profile")
    public String profile() {
        return "";
    }
}
