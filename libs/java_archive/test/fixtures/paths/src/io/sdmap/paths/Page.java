// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.paths;

/** A view with a name, like Spring's ModelAndView. */
public class Page {
    private String name;

    public Page() {
    }

    public Page(String name) {
        this.name = name;
    }

    public void setName(String name) {
        this.name = name;
    }

    public Page add(String key, Object value) {
        return this;
    }
}
