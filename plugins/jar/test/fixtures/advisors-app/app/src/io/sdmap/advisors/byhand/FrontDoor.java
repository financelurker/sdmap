// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

/** The object behind a ProxyFactoryBean. */
public class FrontDoor implements Door {
    @Override
    public void open() {
        System.out.println("frontdoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
