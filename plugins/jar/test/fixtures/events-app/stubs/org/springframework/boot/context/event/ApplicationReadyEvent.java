// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in
// the bytecode of the events app; this file is never packaged.
package org.springframework.boot.context.event;

import org.springframework.context.ApplicationEvent;

public class ApplicationReadyEvent extends ApplicationEvent {
    public ApplicationReadyEvent(Object source) {
        super(source);
    }
}
