// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.integration.dsl;

public class IntegrationFlowBuilder {
    public <P> IntegrationFlowBuilder handle(GenericHandler<P> handler) {
        return this;
    }

    public IntegrationFlowBuilder channel(String name) {
        return this;
    }

    public IntegrationFlow get() {
        throw new UnsupportedOperationException();
    }
}
