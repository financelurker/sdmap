// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import org.springframework.stereotype.Repository;

/** The generic DAO bound to tags. */
@Repository
public class TagDao extends GenericDao<Tag> {
  public TagDao() {
    super(Tag.class);
  }
}
