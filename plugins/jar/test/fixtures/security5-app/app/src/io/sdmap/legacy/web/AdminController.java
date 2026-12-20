// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.legacy.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Administration: statistics for the role ADMIN, resets by expression. */
@RestController
@RequestMapping("/admin")
public class AdminController {
    @GetMapping("/stats")
    public String stats() {
        return "";
    }

    @PostMapping("/reset")
    public void reset() {
    }
}
