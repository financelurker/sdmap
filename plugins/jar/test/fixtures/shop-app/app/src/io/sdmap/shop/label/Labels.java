// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.repository.NoRepositoryBean;

/** The base interface of the repositories. */
@NoRepositoryBean
public interface Labels<T> extends JpaRepository<T, Long>, Checked<T> {}
