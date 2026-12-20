// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.PostPersist;
import jakarta.persistence.PostUpdate;
import jakarta.persistence.PrePersist;
import jakarta.persistence.PreRemove;
import jakarta.persistence.PreUpdate;
import org.springframework.jdbc.core.JdbcTemplate;

/** Tells others about orders that were stored, and checks those to be removed. */
public class OrderListener {
    private static final JdbcTemplate JDBC = new JdbcTemplate();

    @PostPersist
    void created(Order order) {
        JDBC.update("insert into order_log (text) values (?)", order.getStatus());
    }

    @PreRemove
    void removing(Object entity) {}

    /** Runs before an order is stored or changed. */
    @PrePersist
    @PreUpdate
    void check(Order order) {}

    /** Runs before an order is stored and after it was changed. */
    @PrePersist
    @PostUpdate
    void mixed(Order order) {}

    /** Not a callback: no annotation. */
    void helper(Order order) {}
}
