// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.data.jpa.repository.JpaRepository;

/** A repository whose entity maps to no table. */
public interface NoteRepository extends JpaRepository<Note, Long> {
}
