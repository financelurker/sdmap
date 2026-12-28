// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.shop.catalog;

import java.util.List;
import org.springframework.stereotype.Service;

/** The generic service bound to tags. */
@Service
public class TagService extends NamedService<Tag> {
  public TagService(TagRepository tags) {
    super(tags);
  }

  public Tag load(Long id) {
    return one(id);
  }

  public boolean check(Long id) {
    return known(id);
  }

  public void add(String name, Tag tag) {
    store(tag);
  }

  public void addBoth(Tag first, Tag second) {
    store(first);
    store(second);
  }

  public void addAndList(Tag tag, List<Tag> stored) {
    storeAndList(tag, stored);
  }
}
