// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.archive;

import org.springframework.stereotype.Service;

/** Methods that aspects let run always, under a condition or never. */
@Service
public class ArchiveService {
    public String store(String name) {
        return name;
    }

    public String find(String name) {
        return name;
    }

    public void drop(String name) {
    }

    public void close() {
        throw new IllegalStateException();
    }
}
