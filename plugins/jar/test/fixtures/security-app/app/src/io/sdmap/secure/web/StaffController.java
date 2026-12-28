// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Endpoints whose rules other methods add. */
@RestController
@RequestMapping("/staff")
public class StaffController {
    @GetMapping("/area/desk")
    public String areaDesk() {
        return "";
    }

    @GetMapping("/area/keys")
    public String areaKeys() {
        return "";
    }

    @GetMapping("/area/vault")
    public String areaVault() {
        return "";
    }

    @GetMapping("/area/plans")
    public String areaPlans() {
        return "";
    }

    @GetMapping("/area/lost")
    public String areaLost() {
        return "";
    }

    @GetMapping("/made/keys")
    public String madeKeys() {
        return "";
    }

    @GetMapping("/made/list")
    public String madeList() {
        return "";
    }

    @GetMapping("/vendor/first")
    public String vendorFirst() {
        return "";
    }

    @GetMapping("/vendor/second")
    public String vendorSecond() {
        return "";
    }

    @GetMapping("/shift/plan")
    public String shiftPlan() {
        return "";
    }
}
