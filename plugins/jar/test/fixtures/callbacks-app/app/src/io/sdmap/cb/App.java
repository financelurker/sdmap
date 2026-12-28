// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.context.annotation.Configuration;
import org.springframework.transaction.annotation.EnableTransactionManagement;

/** The application's start class, with transactions. */
@Configuration
@EnableTransactionManagement
public final class App {
    private App() {}

    public static void main(String[] args) {}
}
