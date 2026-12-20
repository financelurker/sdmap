// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.data.repository.CrudRepository;
import org.springframework.transaction.annotation.Transactional;

/**
 * Orders, stored through Spring Data: the inherited methods are
 * transactional without any annotation, a declared one only with one.
 */
public interface OrderRepository extends CrudRepository<Order, Long> {
    @Transactional(timeout = 10)
    long countByIdGreaterThan(long id);

    long countByIdLessThan(long id);
}
