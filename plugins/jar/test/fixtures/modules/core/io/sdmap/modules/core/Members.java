// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.modules.core;

import org.springframework.data.jpa.repository.JpaRepository;

/** A repository that only the other module uses. */
public interface Members extends JpaRepository<Member, Long> {
}
