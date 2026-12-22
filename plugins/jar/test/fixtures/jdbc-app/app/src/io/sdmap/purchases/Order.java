// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import java.util.List;
import java.util.Map;
import org.springframework.data.annotation.Id;
import org.springframework.data.annotation.Transient;
import org.springframework.data.jdbc.core.mapping.AggregateReference;
import org.springframework.data.relational.core.mapping.Column;
import org.springframework.data.relational.core.mapping.Embedded;
import org.springframework.data.relational.core.mapping.MappedCollection;
import org.springframework.data.relational.core.mapping.Table;

@Table("purchase")
public class Order extends Audited {
    static int created;

    @Id Long id;

    @Column("order_no")
    String number;

    Status status;
    Money total;
    AggregateReference<Customer, Long> customer;

    @Embedded.Nullable(prefix = "ship_")
    Address address;

    @MappedCollection(idColumn = "purchase_no", keyColumn = "position")
    List<OrderLine> lines;

    Payment payment;
    Map<String, Discount> discounts;

    @Transient Payment lastTried;
}
