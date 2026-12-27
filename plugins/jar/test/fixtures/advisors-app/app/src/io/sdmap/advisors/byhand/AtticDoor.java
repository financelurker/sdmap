// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

import org.springframework.stereotype.Service;

/** A bean that a BeanNameAutoProxyCreator finds by its name. */
@Service("attic")
public class AtticDoor implements Door {
    @Override
    public void open() {
        System.out.println("atticdoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
