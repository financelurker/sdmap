// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

import java.util.function.Supplier;

/** Calls methods in every way that resolution and dispatch tell apart. */
public class Client {
    public String run(Greeting greeting, Polite polite, Fixed fixed, Both both, Product product) {
        Supplier<String> later = polite::text;
        return greeting.text()
                + polite.shout()
                + fixed.value()
                + both.hello()
                + product.label()
                + helper()
                + twice(later.get());
    }

    private String helper() {
        return "helper";
    }

    static String twice(String s) {
        return s + s;
    }
}
