// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

/** Holds a text and sends one for the classes below. */
abstract class Base {
    protected final String host;

    Base(String host) {
        this.host = host;
    }

    protected void sendFromBase(String text) {
        Texts.send("base " + text);
    }
}
