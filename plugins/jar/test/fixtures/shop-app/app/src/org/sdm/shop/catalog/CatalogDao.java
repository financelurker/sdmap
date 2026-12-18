// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.catalog;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import jakarta.persistence.criteria.CriteriaBuilder;
import jakarta.persistence.criteria.CriteriaQuery;
import java.util.List;
import org.springframework.stereotype.Repository;

/** Data access through the JPA EntityManager. */
@Repository
public class CatalogDao {
  @PersistenceContext private EntityManager em;

  public List<Product> byName(String name) {
    return em.createQuery("select p from Product p where p.name = :name", Product.class)
        .getResultList();
  }

  public List<ProductName> names() {
    return em.createQuery(
            "select new org.sdm.shop.catalog.ProductName(p.id, p.name) from Product p",
            ProductName.class)
        .getResultList();
  }

  public int purgeTags() {
    return em.createQuery("delete from Tag t where t.name is null").executeUpdate();
  }

  public List<?> audit() {
    return em.createNativeQuery("SELECT note FROM shop.order_audit").getResultList();
  }

  public Product product(Long id) {
    return em.find(Product.class, id);
  }

  public Tag tagReference(Product product) {
    return em.getReference(Tag.class, product.hashCode());
  }

  public void add(Tag tag) {
    em.persist(tag);
  }

  public void addNew() {
    em.persist(new Tag());
  }

  public List<Tag> named() {
    return em.createNamedQuery("Tag.byName", Tag.class).getResultList();
  }

  public void close() {
    em.createNamedStoredProcedureQuery("Invoice.close").execute();
  }

  public void archive() {
    em.createStoredProcedureQuery("shop.archive_orders").execute();
  }

  public CriteriaQuery<Product> criteria() {
    CriteriaBuilder cb = em.getCriteriaBuilder();
    CriteriaQuery<Product> query = cb.createQuery(Product.class);
    query.from(Product.class);
    return query;
  }

  public void criteriaDelete() {
    em.getCriteriaBuilder().createCriteriaDelete(Tag.class);
  }

  public List<?> anything(String jpql) {
    return em.createQuery(jpql).getResultList();
  }
}
