// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.integration.dsl;

import java.util.function.Consumer;
import org.springframework.integration.file.dsl.FileInboundChannelAdapterSpec;

public interface IntegrationFlow {
    static IntegrationFlowBuilder from(
            FileInboundChannelAdapterSpec source, Consumer<SourcePollingChannelAdapterSpec> endpoint) {
        return new IntegrationFlowBuilder();
    }
}
