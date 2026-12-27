// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

/** The object behind a proxy in XML, in some tests. */
public class SideDoor implements Door {
    @Override
    public void open() {
        System.out.println("sidedoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
