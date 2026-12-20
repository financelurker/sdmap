// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Public pages: reading is open, writing is not; assets are ignored. */
@RestController
@RequestMapping("/public")
public class PublicController {
    @GetMapping("/info")
    public String info() {
        return "";
    }

    @PostMapping("/feedback")
    public void feedback() {
    }

    /** Any section, the ignored assets included. */
    @GetMapping("/{section}/{file}")
    public String file(String section, String file) {
        return file;
    }

    @GetMapping("/assets/{name}")
    public String asset(String name) {
        return name;
    }
}
