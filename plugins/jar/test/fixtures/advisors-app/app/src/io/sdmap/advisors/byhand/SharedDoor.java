// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

import org.springframework.stereotype.Service;

/** A bean that another bean wraps in a proxy. */
@Service
public class SharedDoor implements Door {
    @Override
    public void open() {
        System.out.println("shareddoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
