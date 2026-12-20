// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Administration, for the role ADMIN. */
@RestController
@RequestMapping("/admin")
public class AdminController {
    @GetMapping("/users")
    public String users() {
        return "";
    }

    @PostMapping("/purge")
    public void purge() {
    }
}
