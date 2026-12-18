// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.aspects;

import org.springframework.transaction.annotation.Transactional;

/** Not a bean: no proxy, so no transaction. */
@Transactional
public class Helper {
    public void help() {
    }
}
