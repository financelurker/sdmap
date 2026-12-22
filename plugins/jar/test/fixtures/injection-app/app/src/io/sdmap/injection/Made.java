// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.beans.factory.FactoryBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.stereotype.Component;

/** Beans that code makes: by `@Bean` methods and by a FactoryBean. */
@Configuration
public class Made {
    @Bean
    Clock clock() {
        return new SystemClock();
    }

    @Bean
    Greeter greeter() {
        return () -> "hello";
    }

    /** The class of this bean is not in the code of the method. */
    @Bean
    Codec codec(Clock clock) {
        return Codec.of(clock);
    }
}

interface Clock {
    long now();
}

class SystemClock implements Clock {
    @Override
    public long now() {
        return 0;
    }
}

interface Greeter {
    String greet();
}

interface Codec {
    String encode(String text);

    static Codec of(Clock clock) {
        return text -> text + clock.now();
    }
}

interface Gateway {
    void call();
}

class HttpGateway implements Gateway {
    @Override
    public void call() {
    }
}

@Component
class GatewayFactory implements FactoryBean<Gateway> {
    @Override
    public Gateway getObject() {
        return new HttpGateway();
    }

    @Override
    public Class<?> getObjectType() {
        return Gateway.class;
    }
}
