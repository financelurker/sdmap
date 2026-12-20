// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Implements handle(Object) of Handler through a bridge to handle(String). */
public class TextHandler implements Handler<String> {
    @Override
    public void handle(String value) {
        System.out.println(value);
    }
}
