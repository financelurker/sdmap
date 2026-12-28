// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.Entity;
import jakarta.persistence.ExcludeDefaultListeners;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.PrePersist;
import jakarta.persistence.Table;

/** A line of an order: stored and removed with its order, priced before it is stored;
 * without the default listener of orm.xml. */
@Entity
@Table(name = "order_lines")
@ExcludeDefaultListeners
public class OrderLine {
    @Id
    private long id;

    @ManyToOne
    private Order order;

    private long price;

    @PrePersist
    void priced() {
        price = 1;
    }

    void setPrice(long price) {
        this.price = price;
    }
}
