// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

import org.springframework.stereotype.Service;

/** A bean that a BeanNameAutoProxyCreator finds by the pattern of its name. */
@Service
public class CellarDoor implements Door {
    @Override
    public void open() {
        System.out.println("cellardoor");
    }

    public void close() {
        System.out.println("closed");
    }
}
