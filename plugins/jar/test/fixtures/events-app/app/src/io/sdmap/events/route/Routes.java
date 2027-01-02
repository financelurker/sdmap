// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.route;

import org.springframework.context.ApplicationEvent;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Component;

/** Publishers of the application's own, which decide whether Spring gets an event. */
@Component
public class Routes {
    public static class Passed {}

    public static class Routed {}

    public static class First {}

    public static class Second {}

    public static class Old extends ApplicationEvent {
        public Old(Object source) {
            super(source);
        }
    }

    /** Hands each event on. */
    static class Through implements ApplicationEventPublisher {
        private final ApplicationEventPublisher spring;

        Through(ApplicationEventPublisher spring) {
            this.spring = spring;
        }

        @Override
        public void publishEvent(Object event) {
            spring.publishEvent(event);
        }
    }

    /** Hands an event on only if it is switched on. */
    static class Router implements ApplicationEventPublisher {
        private final ApplicationEventPublisher spring;
        private final boolean on;

        Router(ApplicationEventPublisher spring, boolean on) {
            this.spring = spring;
            this.on = on;
        }

        @Override
        public void publishEvent(Object event) {
            if (on) {
                here(event);
            }
        }

        private void here(Object event) {
            spring.publishEvent(event);
        }
    }

    private final ApplicationEventPublisher spring;
    private final boolean on;

    public Routes(ApplicationEventPublisher spring) {
        this.spring = spring;
        this.on = spring.hashCode() > 0;
    }

    private ApplicationEventPublisher through() {
        return new Through(spring);
    }

    private ApplicationEventPublisher router() {
        return new Router(spring, on);
    }

    public void pass() {
        through().publishEvent(new Passed());
    }

    public void route() {
        router().publishEvent(new Routed());
    }

    public void both() {
        router().publishEvent(new First());
        spring.publishEvent(new Second());
    }

    public void old() {
        router().publishEvent(new Old(this));
    }
}
