// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import java.util.List;
import org.springframework.data.jdbc.repository.query.Modifying;
import org.springframework.data.jdbc.repository.query.Query;
import org.springframework.data.repository.CrudRepository;

public interface OrderRepository extends CrudRepository<Order, Long> {
    record NumberOnly(String number) {}

    List<Order> findByNumber(String number);

    List<NumberOnly> findNumbersByStatus(Status status);

    boolean existsByNumber(String number);

    @Query("select * from purchase where total > :total")
    List<Order> above(long total);

    @Query("select p.order_no from purchase p join customer c on c.id = p.customer")
    List<String> numbers();

    @Modifying
    @Query("update order_line set product = :product")
    int rename(String product);
}
