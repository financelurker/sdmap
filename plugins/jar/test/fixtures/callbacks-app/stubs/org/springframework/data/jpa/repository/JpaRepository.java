// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.jpa.repository;

import org.springframework.data.repository.CrudRepository;

/** Placeholder with the real name. */
public interface JpaRepository<T, ID> extends CrudRepository<T, ID> {
    void flush();

    T getReferenceById(ID id);
}
