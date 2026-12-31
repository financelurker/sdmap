// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in
// the bytecode of the sample app; this file is never packaged.
package org.springframework.context;

public interface ApplicationContext {
    <T> T getBean(String name, Class<T> type);
}
