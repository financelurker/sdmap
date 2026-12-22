// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import org.springframework.data.repository.reactive.ReactiveCrudRepository;

public interface VisitRepository extends ReactiveCrudRepository<Customer, Long> {
    Object findByCity(String city);
}
