// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.shop.catalog;

/** Tags, through a base that binds the ID and leaves the entity open, and a fragment. */
public interface TagRepository extends NamedRepository<Tag>, TagRepositoryCustom {
}
