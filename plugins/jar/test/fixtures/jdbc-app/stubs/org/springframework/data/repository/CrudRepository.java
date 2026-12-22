// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.data.repository;

import java.util.Optional;

public interface CrudRepository<T, ID> {
    <S extends T> S save(S entity);

    Optional<T> findById(ID id);

    long count();

    void deleteById(ID id);
}
