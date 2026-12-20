// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;

/** A fragment of the tag repository with code of its own. */
public interface TagRepositoryCustom {
  List<Tag> findPopular();
}
