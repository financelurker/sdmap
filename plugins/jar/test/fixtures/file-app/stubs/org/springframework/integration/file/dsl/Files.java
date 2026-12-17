// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.integration.file.dsl;

import java.io.File;

public final class Files {
    private Files() {}

    public static FileInboundChannelAdapterSpec inboundAdapter(File directory) {
        return new FileInboundChannelAdapterSpec();
    }
}
