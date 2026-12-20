// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.service;

/** A helper that is not a bean: no proxy, no advice. */
public class MoneyUtil {
    public long round(double amount) {
        return Math.round(amount);
    }
}
