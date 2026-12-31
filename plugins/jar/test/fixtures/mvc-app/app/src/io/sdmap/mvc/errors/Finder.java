// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.errors;

import org.springframework.stereotype.Service;

/** Throws what its callers may catch. */
@Service
public class Finder {
    public void find(String x) {
        if (x != null) {
            throw new Missing(x);
        }
    }
}
