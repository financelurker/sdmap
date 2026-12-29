// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.transaction.annotation.Transactional;

/** Spring does not apply the setting to the methods that the interface inherits. */
@Transactional(readOnly = true)
public interface ArchiveRepository extends JpaRepository<Order, Long> {}
