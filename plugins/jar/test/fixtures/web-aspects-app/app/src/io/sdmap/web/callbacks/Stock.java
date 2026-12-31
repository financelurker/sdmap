// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import com.fasterxml.jackson.annotation.JsonIgnore;
import java.io.File;

/** Written as JSON: one getter has an effect, one is left out, one gives a field. */
public class Stock {
    private String name;

    public String getName() {
        return name;
    }

    public boolean isCounted() {
        return new File("counted").delete();
    }

    @JsonIgnore
    public boolean isHidden() {
        return new File("hidden").delete();
    }

    public Shelf getShelf() {
        return null;
    }
}
