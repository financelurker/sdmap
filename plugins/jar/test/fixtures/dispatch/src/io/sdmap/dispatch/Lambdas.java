// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Implements interfaces of the application with lambdas and method references. */
public class Lambdas {
    public Greeting lambda() {
        return () -> "lambda";
    }

    public Greeting reference() {
        return this::name;
    }

    public Greeting polite(Polite polite) {
        return polite::text;
    }

    public MyConsumer consumer() {
        return s -> System.out.println(s);
    }

    public Handler<String> library() {
        return String::trim;
    }

    String name() {
        return "name";
    }
}
