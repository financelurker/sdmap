// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import java.util.List;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.EntityGraph;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.JpaSpecificationExecutor;
import org.springframework.data.jpa.repository.Query;

/** Lines, by what their orders have. */
public interface LineRepository
        extends JpaRepository<OrderLine, Long>, JpaSpecificationExecutor<OrderLine> {
    @Query("select l.id from OrderLine l where l.order.status = 'late'")
    List<Long> late();

    /** The table of the lines has the key of the order. */
    @Query("select l.id from OrderLine l where l.order.id = ?1 or l.order = ?2")
    List<Long> of(long id, Order order);

    /** Whether this joins the orders depends on the version of Spring Data JPA. */
    long countByOrderId(long id);

    @EntityGraph(attributePaths = "order")
    List<OrderLine> findByPrice(long price);

    List<OrderLine> findByPriceNotNull(Pageable page);
}
