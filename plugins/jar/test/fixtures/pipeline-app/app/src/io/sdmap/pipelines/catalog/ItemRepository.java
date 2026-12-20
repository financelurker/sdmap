// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.catalog;

import java.util.List;
import org.springframework.stereotype.Repository;
import reactor.core.publisher.Flux;

@Repository
public class ItemRepository {
  public Flux<Item> saveAll(List<Item> items) {
    return null;
  }
}
