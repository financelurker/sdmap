// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import jakarta.validation.constraints.NotBlank;
import org.springframework.stereotype.Service;
import org.springframework.validation.annotation.Validated;

/** Validates the arguments of its methods that carry constraints. */
@Service
@Validated
public class SignupService {
    public void register(@NotBlank String name) {
    }

    public void welcome(String name) {
    }
}
