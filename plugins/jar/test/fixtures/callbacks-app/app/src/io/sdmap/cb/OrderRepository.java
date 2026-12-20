// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

/**
 * Orders: a finder, a query that selects orders, one that counts them,
 * and a bulk update that goes past their callbacks.
 */
public interface OrderRepository extends JpaRepository<Order, Long> {
    List<Order> findByStatus(String status);

    @Query("select o from Order o where o.status = 'late'")
    List<Order> late();

    @Query("select count(o) from Order o")
    long total();

    @Modifying
    @Query("update Order o set o.status = 'closed'")
    int closeAll();
}
