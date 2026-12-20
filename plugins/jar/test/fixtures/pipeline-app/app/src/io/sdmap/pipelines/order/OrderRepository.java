// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.order;

import java.util.List;
import org.springframework.stereotype.Repository;
import reactor.core.publisher.Mono;

@Repository
public class OrderRepository {
  public List<Order> findByCustomer(long customerId) {
    return List.of();
  }

  public Mono<Order> findById(long id) {
    return null;
  }

  public void save(Order order) {}
}
