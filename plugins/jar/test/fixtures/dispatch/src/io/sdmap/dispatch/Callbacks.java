// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Calls through a generic interface and a lambda. */
public class Callbacks {
    public void run(Handler<String> handler, Greeting greeting) {
        handler.handle("text");
        Runnable later = () -> greeting.text();
        later.run();
    }
}
