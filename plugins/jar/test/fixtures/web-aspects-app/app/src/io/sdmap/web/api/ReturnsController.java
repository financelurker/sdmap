// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.api;

import java.util.Optional;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Returned goods: which of the exception handlers can run for which method. */
@RestController
@RequestMapping("/api/returns")
public class ReturnsController {
    /** An exception of the application. */
    public static class UnknownReturn extends RuntimeException {}

    /** Nothing here creates an UnknownReturn. */
    @GetMapping
    public String all() {
        return "";
    }

    @GetMapping("/last")
    public String last() {
        return Optional.<String>empty().orElseThrow(UnknownReturn::new);
    }

    /** Surely handled by gone(). */
    @GetMapping("/old")
    public String old() {
        throw new IllegalStateException("gone");
    }

    /** Handlers of two advice classes without an order match: either may run. */
    @GetMapping("/count")
    public String count() {
        throw new IllegalArgumentException("count");
    }

    @ExceptionHandler(UnknownReturn.class)
    public String unknown(UnknownReturn e) {
        return "";
    }

    @ExceptionHandler(IllegalStateException.class)
    public String gone(IllegalStateException e) {
        return "";
    }
}
