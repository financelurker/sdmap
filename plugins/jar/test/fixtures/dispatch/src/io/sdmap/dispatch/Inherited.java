// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

/** Calls methods that classes of the application inherit from library types. */
public class Inherited {
    public String run(MyConsumer consumer, Words words) {
        consumer.accept("text");
        return words.get(0);
    }
}
