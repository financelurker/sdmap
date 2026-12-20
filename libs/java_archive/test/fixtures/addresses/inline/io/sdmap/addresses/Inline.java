// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.addresses;

/** Compiled with -XDstringConcat=inline: concatenation as StringBuilder calls, as before Java 9. */
public class Inline {
    private String prefix;

    public void concat(long id) {
        Exporter.use("/orders/" + id + "/items");
    }

    public void field(long id) {
        Exporter.use(prefix + "/orders/" + id);
    }
}
