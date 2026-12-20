// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.admin;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Administration, behind the admin interceptor except for its health check. */
@RestController
@RequestMapping("/admin")
public class AdminController {
    @GetMapping("/health")
    public String health() {
        return "";
    }

    @PostMapping("/purge")
    public void purge() {
    }
}
