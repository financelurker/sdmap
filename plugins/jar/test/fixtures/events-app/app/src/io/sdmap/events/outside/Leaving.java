// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.events.outside;

import static org.springframework.modulith.events.EventExternalizationConfiguration.annotatedAsExternalized;
import static org.springframework.modulith.events.EventExternalizationConfiguration.externalizing;

import org.springframework.modulith.events.EventExternalizationConfiguration;
import org.springframework.modulith.events.RoutingTarget;

/** Ways to say which events leave; an application has one of them as its bean. */
public class Leaving {
    private static final String TOPIC = "kinds.by-type";

    EventExternalizationConfiguration defaults() {
        return EventExternalizationConfiguration.defaults("io.sdmap.events").build();
    }

    EventExternalizationConfiguration annotated() {
        return externalizing().select(annotatedAsExternalized()).mapping(e -> e).build();
    }

    EventExternalizationConfiguration byType() {
        return externalizing()
                .selectByType(Outside.Kind.class)
                .routeAll(e -> RoutingTarget.forTarget("others").withoutKey())
                .route(Outside.Special.class, e -> RoutingTarget.forTarget(TOPIC).andKey("" + e.id()))
                .build();
    }

    EventExternalizationConfiguration byPackage() {
        return externalizing()
                .selectByPackage("io.sdmap.events.outside")
                .route(Outside.Inside.class, e -> RoutingTarget.forTarget("inside").withoutKey())
                .routeAll(e -> RoutingTarget.forTarget("all").withoutKey())
                .build();
    }

    EventExternalizationConfiguration byAnnotation() {
        return externalizing().selectAndRoute(Named.class, Named::value).build();
    }

    EventExternalizationConfiguration inCode() {
        return externalizing()
                .select(e -> e.toString().isEmpty())
                .route(Outside.Inside.class, e -> RoutingTarget.forTarget("inside").withoutKey())
                .build();
    }

    EventExternalizationConfiguration computed() {
        return externalizing()
                .selectByType(Outside.Inside.class)
                .routeAll(e -> RoutingTarget.forTarget(e.toString()).withoutKey())
                .build();
    }

    EventExternalizationConfiguration disabled() {
        return EventExternalizationConfiguration.disabled();
    }
}
