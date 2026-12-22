// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Lookup;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.stereotype.Component;

/** A bean that gets others injected in each way, and calls them. */
@Component
public class Client extends Base {
    private final Notifier notifier;
    private final List<Notifier> all;
    private final Handler<Order> orders;
    private final Clock clock;
    private final Greeter greeter;
    private final Codec codec;
    private final Gateway gateway;
    private final Mapper mapper;

    @Autowired
    @Qualifier("mailNotifier")
    private Notifier mail;

    @Autowired
    private Store memory;

    @Autowired
    private Map<String, Store> stores;

    private ObjectProvider<Store> provider;

    Client(Notifier notifier, List<Notifier> all, Store fileStore, Handler<Order> orders,
            Clock clock, Greeter greeter, Codec codec, Gateway gateway, Mapper mapper) {
        super(fileStore);
        this.notifier = notifier;
        this.all = all;
        this.orders = orders;
        this.clock = clock;
        this.greeter = greeter;
        this.codec = codec;
        this.gateway = gateway;
        this.mapper = mapper;
    }

    @Autowired
    void setProvider(ObjectProvider<Store> provider) {
        this.provider = provider;
    }

    @Lookup
    Notifier fresh() {
        return null;
    }

    public String run(String key, Notifier given) {
        notifier.send();
        mail.send();
        inherited.send();
        fresh().send();
        for (Notifier each : all) {
            each.send();
        }
        given.send();
        memory.save();
        getStore().save();
        stores.get(key).save();
        provider.getObject().save();
        orders.handle(new Order());
        gateway.call();
        clock.now();
        return mapper.map(codec.encode(greeter.greet()));
    }
}
