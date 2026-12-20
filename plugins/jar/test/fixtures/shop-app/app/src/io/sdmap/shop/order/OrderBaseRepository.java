// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.repository.NoRepositoryBean;

/** The methods that the base class of the order repositories adds. */
@NoRepositoryBean
public interface OrderBaseRepository<T, ID> extends JpaRepository<T, ID> {
    void reload(T entity);

    int archiveAll();

    T require(ID id);
}
