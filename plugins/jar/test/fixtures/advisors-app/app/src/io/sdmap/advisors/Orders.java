// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import org.springframework.stereotype.Service;

@Service
public class Orders {
    @Marked
    public String find(String id) {
        return id;
    }

    public void save(String id) {
        if (id == null) {
            throw new IllegalArgumentException("id");
        }
    }

    public void saveAll() {
        save("all");
    }
}
