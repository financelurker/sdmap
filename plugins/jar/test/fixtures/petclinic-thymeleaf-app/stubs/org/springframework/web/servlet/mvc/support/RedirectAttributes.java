// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in
// the bytecode of the app; this file is never packaged.
package org.springframework.web.servlet.mvc.support;

public interface RedirectAttributes {
    RedirectAttributes addAttribute(String name, Object value);

    RedirectAttributes addFlashAttribute(String name, Object value);
}
