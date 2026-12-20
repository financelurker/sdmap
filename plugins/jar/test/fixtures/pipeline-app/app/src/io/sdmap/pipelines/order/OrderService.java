// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.order;

import static java.util.Comparator.comparing;
import static java.util.stream.Collectors.toList;

import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeoutException;
import io.sdmap.pipelines.pricing.Price;
import io.sdmap.pipelines.pricing.PricingService;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import reactor.core.publisher.Mono;

@Service
public class OrderService {
  private final OrderRepository repo;
  private final PricingService pricing;
  private final Outbox outbox;
  private final Mailer mailer;
  private final TransactionTemplate tx;
  private final ExecutorService executor;

  public OrderService(
      OrderRepository repo,
      PricingService pricing,
      Outbox outbox,
      Mailer mailer,
      TransactionTemplate tx,
      ExecutorService executor) {
    this.repo = repo;
    this.pricing = pricing;
    this.outbox = outbox;
    this.mailer = mailer;
    this.tx = tx;
    this.executor = executor;
  }

  public List<OrderDto> openOrders(long customerId) {
    return repo.findByCustomer(customerId).stream()
        .filter(o -> o.isOpen() && pricing.isValid(o))
        .map(this::toDto)
        .sorted(comparing(OrderDto::date))
        .collect(toList());
  }

  public Mono<OrderDto> pricedOrder(long id) {
    return repo.findById(id)
        .switchIfEmpty(Mono.error(new OrderNotFound(id)))
        .flatMap(o -> pricing.price(o))
        .map(this::toDto)
        .onErrorResume(TimeoutException.class, e -> fallback(id));
  }

  public void confirm(Order order) {
    tx.execute(
        status -> {
          repo.save(order);
          outbox.publish(order);
          return null;
        });
    executor.submit(() -> mailer.send(order));
  }

  private OrderDto toDto(Order order) {
    return new OrderDto(order.id(), order.date());
  }

  private OrderDto toDto(Price price) {
    return new OrderDto(price.orderId(), null);
  }

  private Mono<OrderDto> fallback(long id) {
    return null;
  }
}
