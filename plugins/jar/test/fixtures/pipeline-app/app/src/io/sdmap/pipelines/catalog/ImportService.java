// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.catalog;

import org.springframework.stereotype.Service;
import reactor.core.publisher.Flux;
import reactor.core.publisher.Mono;

@Service
public class ImportService {
  private final CatalogClient client;
  private final ItemRepository itemRepo;

  public ImportService(CatalogClient client, ItemRepository itemRepo) {
    this.client = client;
    this.itemRepo = itemRepo;
  }

  public Mono<Void> importAll(Flux<String> ids) {
    return ids.flatMap(id -> client.fetch(id), 4)
        .filter(Item::isActive)
        .buffer(100)
        .concatMap(batch -> itemRepo.saveAll(batch))
        .then();
  }
}
