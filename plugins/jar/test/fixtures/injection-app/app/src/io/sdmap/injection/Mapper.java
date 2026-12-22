// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.injection;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.context.annotation.Primary;
import org.springframework.stereotype.Component;

/** A decorator in front of a generated implementation, as MapStruct writes them. */
public interface Mapper {
    String map(String name);
}

@Component
@Primary
class MapperDecorator implements Mapper {
    @Autowired
    @Qualifier("delegate")
    private Mapper delegate;

    @Override
    public String map(String name) {
        return delegate.map(name).trim();
    }
}

@Component
@Qualifier("delegate")
class MapperImpl_ implements Mapper {
    @Override
    public String map(String name) {
        return name;
    }
}
