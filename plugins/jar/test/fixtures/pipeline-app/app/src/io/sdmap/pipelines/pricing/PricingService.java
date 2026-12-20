// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.pricing;

import io.sdmap.pipelines.order.Order;
import org.springframework.stereotype.Service;
import reactor.core.publisher.Mono;

@Service
public class PricingService {
  public boolean isValid(Order order) {
    return order.id() > 0;
  }

  public Mono<Price> price(Order order) {
    return null;
  }
}
