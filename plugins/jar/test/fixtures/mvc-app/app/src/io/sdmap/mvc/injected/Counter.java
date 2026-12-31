// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

import java.util.function.IntConsumer;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/** A bean of a type of the JDK that is a class of its own. */
@Component
public class Counter implements IntConsumer {
    @Autowired
    JdbcTemplate jdbc;

    @Override
    public void accept(int count) {
        jdbc.update("insert into b_component values (1)");
    }
}
