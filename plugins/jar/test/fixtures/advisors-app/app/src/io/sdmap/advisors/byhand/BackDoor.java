// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

/** The object behind a ProxyFactory. */
public class BackDoor implements Door {
    @Override
    public void open() {
        System.out.println("backdoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
