// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.order;

import com.querydsl.jpa.impl.JPAQueryFactory;
import java.util.List;
import org.springframework.stereotype.Repository;

/** Orders through Querydsl: a query and a bulk delete. */
@Repository
public class OrderQueries {
  private final JPAQueryFactory queries;

  public OrderQueries(JPAQueryFactory queries) {
    this.queries = queries;
  }

  public List<QPurchaseOrder> all() {
    return queries.selectFrom(QPurchaseOrder.purchaseOrder).fetch();
  }

  public long purge() {
    return queries.delete(QPurchaseOrder.purchaseOrder).execute();
  }
}
