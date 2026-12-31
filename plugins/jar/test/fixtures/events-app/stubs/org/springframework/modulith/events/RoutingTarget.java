// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.modulith.events;

public class RoutingTarget {
    public static RoutingTargetBuilder forTarget(String target) {
        return new RoutingTargetBuilder();
    }

    public static class RoutingTargetBuilder {
        public RoutingTarget andKey(String key) {
            return new RoutingTarget();
        }

        public RoutingTarget withoutKey() {
            return new RoutingTarget();
        }
    }
}
