// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.arguments;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.InitBinder;
import org.springframework.web.bind.annotation.ModelAttribute;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Handler methods with arguments that code of the application gives. */
@RestController
@RequestMapping("/arguments")
public class ArgumentController {
    @ModelAttribute
    public void defaults() {
    }

    @InitBinder
    public void binder() {
    }

    @GetMapping("/user")
    public String user(User user) {
        return "";
    }

    @GetMapping("/account")
    public String account(Account account, Page page) {
        return "";
    }

    @GetMapping("/tenant")
    public String tenant(@Current Tenant tenant) {
        return "";
    }

    @GetMapping("/current")
    public String current(@Current String name) {
        return "";
    }

    @GetMapping("/zone")
    public String zone(@Current @RequestParam("zone") Zone zone) {
        return "";
    }

    @GetMapping("/none")
    public String none() {
        return "";
    }
}
