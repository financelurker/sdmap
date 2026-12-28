// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

/** Hands one of two texts on, to a method that prints it and to one that may not. */
class Chosen {
    boolean on;

    void printed(boolean first) {
        print(first ? "first" : "second");
    }

    void perhaps(boolean first) {
        printIfOn(first ? "first" : "second");
    }

    private void print(String text) {
        System.out.println(text);
    }

    private void printIfOn(String text) {
        if (on) System.out.println(text);
    }
}
