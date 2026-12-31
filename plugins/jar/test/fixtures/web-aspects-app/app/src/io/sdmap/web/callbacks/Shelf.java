// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import java.io.File;

/** Written as JSON within the stock. */
public class Shelf {
    public boolean isFull() {
        return new File("full").delete();
    }
}
