// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.stereotype.Component;

/** Two beans of one interface that only their names tell apart. */
public interface Store {
    void save();
}

@Component
class FileStore implements Store {
    @Override
    public void save() {
    }
}

@Component("memory")
class MemoryStore implements Store {
    @Override
    public void save() {
    }
}
