// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.catalog;

import org.springframework.stereotype.Service;
import reactor.core.publisher.Mono;

@Service
public class CatalogClient {
  public Mono<Item> fetch(String id) {
    return null;
  }
}
