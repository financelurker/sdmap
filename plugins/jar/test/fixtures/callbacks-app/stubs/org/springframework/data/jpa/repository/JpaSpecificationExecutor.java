// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository;

import org.springframework.data.jpa.domain.Specification;

/** Placeholder with the real name and method names. */
public interface JpaSpecificationExecutor<T> {
    long count(Specification<T> specification);
}
