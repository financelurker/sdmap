// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Implements the library method that MyConsumer inherits. */
public class MyConsumerImpl implements MyConsumer {
    @Override
    public void accept(String s) {
        System.out.println(s);
    }
}
