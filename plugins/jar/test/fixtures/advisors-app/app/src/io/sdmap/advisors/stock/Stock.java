// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.stock;

import org.springframework.data.repository.Repository;

/** A repository, whose bean Spring Data makes. */
public interface Stock extends Repository<String, String> {
    String load(String id);
}
