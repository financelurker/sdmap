// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.order;

import jakarta.persistence.EntityManager;
import org.springframework.data.jpa.repository.support.SimpleJpaRepository;

/** The base class of the order repositories (`repositoryBaseClass`), generic in its entity. */
public class OrderRepositoryBase<T, ID> extends SimpleJpaRepository<T, ID>
        implements OrderBaseRepository<T, ID> {
    private final EntityManager em;

    public OrderRepositoryBase(Class<T> domainClass, EntityManager em) {
        super(domainClass, em);
        this.em = em;
    }

    @Override
    public void reload(T entity) {
        em.refresh(entity);
    }

    @Override
    public int archiveAll() {
        return em.createQuery("update " + getDomainClass().getSimpleName() + " set status = 'archived'")
                .executeUpdate();
    }

    @Override
    public T require(ID id) {
        return findById(id).orElseThrow();
    }

    public void routine() {
        em.createStoredProcedureQuery("shop.archive_orders").execute();
    }
}
