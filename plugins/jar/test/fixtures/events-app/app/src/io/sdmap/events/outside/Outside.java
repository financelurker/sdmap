// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.outside;

import java.time.Duration;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.modulith.events.Externalized;
import org.springframework.modulith.events.IncompleteEventPublications;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Publishes events that Spring Modulith sends to a broker. */
@Service
public class Outside {
    @Externalized("orders.out::#{id()}")
    public record Placed(long id) {}

    @Externalized
    public record Unnamed(long id) {}

    @Externalized("#{@names.topic()}")
    public record Computed(long id) {}

    @Externalized(target = "orders.kinds")
    public interface Kind {}

    public record Special(long id) implements Kind {}

    public record Inside(long id) {}

    @Named("orders.named")
    public record Own(long id) {}

    private final ApplicationEventPublisher events;
    private final IncompleteEventPublications open;

    public Outside(ApplicationEventPublisher events, IncompleteEventPublications open) {
        this.events = events;
        this.open = open;
    }

    @Transactional
    public void publish(long id) {
        events.publishEvent(new Placed(id));
        events.publishEvent(new Unnamed(id));
        events.publishEvent(new Computed(id));
        events.publishEvent(new Special(id));
        events.publishEvent(new Inside(id));
        events.publishEvent(new Own(id));
    }

    public void again() {
        open.resubmitIncompletePublicationsOlderThan(Duration.ofHours(1));
    }
}
