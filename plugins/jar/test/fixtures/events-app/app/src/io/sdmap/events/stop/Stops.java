// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.events.stop;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Component;

/** Events that go over a stop before somebody publishes them. */
@Component
public class Stops {
    public static class Pulled {}

    public static class Told {}

    public static class Returned {}

    public static class Raised {}

    /** An aggregate that collects its events. */
    public static class Basket {
        private final List<Object> events = new ArrayList<>();

        void fill() {
            raise(new Pulled());
        }

        private void raise(Object event) {
            events.add(event);
        }

        List<Object> pull() {
            var all = new ArrayList<>(events);
            events.clear();
            return all;
        }

        void tell(Consumer<Object> sink) {
            sink.accept(new Told());
        }
    }

    public record Result(int id, List<Object> events) {}

    /** The application's own port to publish events. */
    public interface Port {
        void raise(Object event);
    }

    private final ApplicationEventPublisher publisher;
    private final Port port;

    public Stops(ApplicationEventPublisher publisher, Port port) {
        this.publisher = publisher;
        this.port = port;
    }

    static Port port(ApplicationEventPublisher publisher) {
        return publisher::publishEvent;
    }

    Result work() {
        return new Result(1, List.of(new Returned()));
    }

    public void pull() {
        var basket = new Basket();
        basket.fill();
        basket.pull().forEach(publisher::publishEvent);
    }

    public void tell() {
        new Basket().tell(publisher::publishEvent);
    }

    public void results() {
        for (Object event : work().events()) publisher.publishEvent(event);
    }

    public void raise() {
        port.raise(new Raised());
    }
}
