// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.catalog;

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
            "select new io.sdmap.shop.catalog.ProductName(p.id, p.name) from Product p",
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

  public List<?> allTags() {
    return anything("select t from Tag t");
  }

  public List<Product> byField(String field) {
    return em.createQuery("select p from Product p where p." + field + " = :value", Product.class)
        .getResultList();
  }

  public int purgeProducts(boolean unnamed) {
    StringBuilder hql = new StringBuilder("delete Product p");
    if (unnamed) {
      hql.append(" where p.name is null");
    }
    return em.createQuery(hql.toString()).executeUpdate();
  }

  public List<?> tagsWithImages() {
    return em.createQuery(
            "select t from Tag t where exists"
                + " (select 1 from Product p join p.images i where p member of t.products)")
        .getResultList();
  }

  public List<Tag> relatedTags(String tag) {
    return em.createQuery(
            "select r from Tag t join t.products p join p.tags r where t.name = :tag", Tag.class)
        .getResultList();
  }

  public List<Product> tagged(String tag) {
    return em.createQuery(
            "select p from Product p join p.tags t join fetch p.images where t.name = :tag",
            Product.class)
        .getResultList();
  }
}
