// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.modulith.events;

import java.lang.annotation.Annotation;
import java.util.function.Function;
import java.util.function.Predicate;

public interface EventExternalizationConfiguration {
    static Router defaults(String... packages) {
        return new Router();
    }

    static Selector externalizing() {
        return new Selector();
    }

    static EventExternalizationConfiguration disabled() {
        return null;
    }

    static Predicate<Object> annotatedAsExternalized() {
        return event -> true;
    }

    class Selector {
        public Router select(Predicate<Object> predicate) {
            return new Router();
        }

        public Router selectByPackage(String basePackage) {
            return new Router();
        }

        public Router selectByType(Class<?> type) {
            return new Router();
        }

        public <T extends Annotation> Router selectAndRoute(Class<T> type, Function<T, String> router) {
            return new Router();
        }
    }

    class Router {
        public Router mapping(Function<Object, Object> mapper) {
            return this;
        }

        public Router routeAll(Function<Object, RoutingTarget> router) {
            return this;
        }

        public <T> Router route(Class<T> type, Function<T, RoutingTarget> router) {
            return this;
        }

        public EventExternalizationConfiguration build() {
            return null;
        }
    }
}
