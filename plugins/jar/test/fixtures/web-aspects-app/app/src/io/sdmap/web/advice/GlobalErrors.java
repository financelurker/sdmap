// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.advice;

import org.springframework.web.bind.annotation.ControllerAdvice;
import org.springframework.web.bind.annotation.ExceptionHandler;

/** The fallback for every controller. */
@ControllerAdvice
public class GlobalErrors {
    @ExceptionHandler(Exception.class)
    public String fallback(Exception e) {
        return "error";
    }
}
