// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample.owner;

import java.util.List;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestMethod;
import org.springframework.web.bind.annotation.RestController;

/** JSON API for owners. */
@RestController
public class OwnerApi {
    private final OwnerService service;

    public OwnerApi(OwnerService service) {
        this.service = service;
    }

    @GetMapping({"/api/owners", "/api/owners/"})
    public List<Owner> list() {
        return service.all();
    }

    @PostMapping("/api/owners/archive")
    public int archive() {
        return service.archive();
    }

    @RequestMapping(value = "/api/ping", method = RequestMethod.GET)
    public String ping() {
        return "pong";
    }
}
