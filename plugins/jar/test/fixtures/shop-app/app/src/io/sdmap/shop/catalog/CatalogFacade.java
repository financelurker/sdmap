// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.stereotype.Service;

/** Uses the generic DAO, the generic service and the fragment. */
@Service
public class CatalogFacade {
  private final TagDao tagDao;
  private final ProductCatalog catalog;
  private final TagRepository tags;

  public CatalogFacade(TagDao tagDao, ProductCatalog catalog, TagRepository tags) {
    this.tagDao = tagDao;
    this.catalog = catalog;
    this.tags = tags;
  }

  public Tag tag(Long id) {
    return tagDao.byId(id);
  }

  public void keepTag(Tag tag) {
    tagDao.store(tag);
  }

  public void keepWanted(Tag tag, boolean wanted) {
    tagDao.storeIf(tag, wanted);
  }

  public void keepAs(Tag tag, boolean fresh) {
    tagDao.storeAs(tag, fresh);
  }

  public Product add(Product product) {
    return catalog.keep(product);
  }

  public List<Tag> popular() {
    return tags.findPopular();
  }

  public void keepBoth(Tag tag, boolean fresh, boolean wanted) {
    if (fresh) {
      tagDao.store(tag);
    }
    tagDao.storeIf(tag, wanted);
  }
}
