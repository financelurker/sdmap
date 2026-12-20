// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.greeting;

/** A tiny library that the sample app bundles. */
public final class Greeter {
    private Greeter() {}

    public static String greet(String greeting, String name) {
        return greeting + ", " + name + "!";
    }
}
