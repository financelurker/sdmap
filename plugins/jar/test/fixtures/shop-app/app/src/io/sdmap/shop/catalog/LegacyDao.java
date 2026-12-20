// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.catalog;

import java.util.List;
import org.hibernate.Session;
import org.springframework.orm.hibernate5.HibernateTemplate;
import org.springframework.stereotype.Repository;

/** Data access through a Hibernate Session and Spring's HibernateTemplate. */
@Repository
public class LegacyDao {
  private final Session session;
  private final HibernateTemplate template;

  public LegacyDao(Session session, HibernateTemplate template) {
    this.session = session;
    this.template = template;
  }

  public Product product(Long id) {
    return session.get(Product.class, id);
  }

  public void store(Tag tag) {
    session.save(tag);
  }

  public List<?> tags() {
    return session.createQuery("from Tag").getResultList();
  }

  public List<?> products(String name) {
    return template.find("from Product p where p.name = ?0", name);
  }

  public int clearTags() {
    return template.bulkUpdate("update Tag set name = null");
  }

  public Tag tag(Long id) {
    return template.get(Tag.class, id);
  }

  public void drop(Tag tag) {
    template.delete(tag);
  }
}
