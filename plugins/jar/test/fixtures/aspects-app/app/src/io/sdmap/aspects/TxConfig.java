// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.context.annotation.Configuration;
import org.springframework.transaction.annotation.EnableTransactionManagement;

/** Switches transactions on, with an order for their interceptor. */
@Configuration
@EnableTransactionManagement(order = 100)
public class TxConfig {
}
