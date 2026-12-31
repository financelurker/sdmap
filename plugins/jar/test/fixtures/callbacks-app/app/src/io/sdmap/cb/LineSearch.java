// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import jakarta.persistence.criteria.CriteriaBuilder;
import jakarta.persistence.criteria.CriteriaQuery;
import jakarta.persistence.criteria.Join;
import jakarta.persistence.criteria.Predicate;
import jakarta.persistence.criteria.Root;
import java.util.List;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;
import org.springframework.stereotype.Service;

/** Searches lines with queries that the code builds: Criteria, specifications and sorting. */
@Service
public class LineSearch {
    private final EntityManager entities;
    private final LineRepository lines;

    public LineSearch(EntityManager entities, LineRepository lines) {
        this.entities = entities;
        this.lines = lines;
    }

    public void byStatus() {
        CriteriaBuilder builder = entities.getCriteriaBuilder();
        CriteriaQuery<OrderLine> query = builder.createQuery(OrderLine.class);
        Root<OrderLine> line = query.from(OrderLine.class);
        query.where(builder.equal(line.get("order").get("status"), "late"));
    }

    /** The table of the lines has the key of the order. */
    public void byKey() {
        CriteriaBuilder builder = entities.getCriteriaBuilder();
        CriteriaQuery<OrderLine> query = builder.createQuery(OrderLine.class);
        Root<OrderLine> line = query.from(OrderLine.class);
        query.where(builder.equal(line.get("order").get("id"), 1));
    }

    public void orders() {
        CriteriaQuery<Order> query = entities.getCriteriaBuilder().createQuery(Order.class);
        query.select(query.from(OrderLine.class).get("order"));
    }

    public void byName(String name) {
        CriteriaBuilder builder = entities.getCriteriaBuilder();
        CriteriaQuery<OrderLine> query = builder.createQuery(OrderLine.class);
        query.where(builder.equal(query.from(OrderLine.class).get(name).get("status"), "late"));
    }

    public Specification<OrderLine> late() {
        return (line, query, builder) ->
                builder.equal(line.get(OrderLine_.order).get("status"), "late");
    }

    public long countJoined() {
        return lines.count((line, query, builder) -> priced(line.join("order"), builder));
    }

    private static Predicate priced(Join<OrderLine, Order> order, CriteriaBuilder builder) {
        return builder.equal(order.join("lines").get("price"), 1);
    }

    public List<OrderLine> sorted() {
        return lines.findByPriceNotNull(
                PageRequest.of(0, 5, Sort.by("price", "order.status").descending()));
    }
}
