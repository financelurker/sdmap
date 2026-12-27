// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import org.springframework.stereotype.Service;

@Marked
@Service
public class Carts {
    public void fill() {
        clear();
    }

    public void clear() {
        System.out.println("empty");
    }
}
