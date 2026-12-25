// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.catalog;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import java.util.List;
import org.springframework.stereotype.Component;

/** Writes through method references, and objects through a method that takes any. */
@Component
public class TagImport {
  @PersistenceContext private EntityManager em;
  private final TagRepository tags;

  public TagImport(TagRepository tags) {
    this.tags = tags;
  }

  public void persistAll(List<Tag> given) {
    given.forEach(em::persist);
  }

  public void saveAll(List<Tag> given) {
    given.forEach(tags::save);
  }

  public void first() {
    write(new Tag());
  }

  public void each(List<Tag> given) {
    for (Tag tag : given) {
      write(tag);
    }
  }

  public void either(boolean product) {
    em.persist(product ? new Gadget() : new Tag());
  }

  private void write(Object entity) {
    em.persist(entity);
  }
}
