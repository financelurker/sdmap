// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import jakarta.persistence.Query;
import jakarta.persistence.criteria.CriteriaDelete;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;

/** Creates queries, which only write once something executes them. */
@Service
public class Queries {
    private final EntityManager entities;
    private final TransactionTemplate transactions;
    private final OrderStore store;
    private boolean on;
    private Query kept;

    public Queries(
            EntityManager entities, TransactionTemplate transactions, OrderStore store) {
        this.entities = entities;
        this.transactions = transactions;
        this.store = store;
    }

    public void executed(int id) {
        Query query = entities.createQuery("delete from Order o where o.id = :id");
        query.setParameter("id", id).setParameter("id", id).executeUpdate();
    }

    public void executedIfOn() {
        Query query = entities.createQuery("delete from Order o");
        if (on) {
            query.executeUpdate();
        }
    }

    public void neverExecuted() {
        entities.createQuery("delete from Order o").setParameter("id", 1);
    }

    public void createdByHelper() {
        create("delete from Order o").executeUpdate();
    }

    public void ignored() {
        create("delete from Customer c");
    }

    public void handedOn() {
        execute(entities.createQuery("delete from Order o"));
    }

    public void maybeExecuted() {
        executeIfOn(entities.createQuery("delete from Order o"));
    }

    public void keep() {
        kept = entities.createQuery("delete from Order o");
    }

    /** Hands its query to an object that keeps it, as {@link #heldForCustomers} does. */
    public void held() {
        new Held(entities.createQuery("delete from Order o")).execute();
    }

    public void heldForCustomers() {
        new Held(entities.createQuery("delete from Customer c")).execute();
    }

    public void executeKept() {
        kept.executeUpdate();
    }

    public void oneOfTwo() {
        Query query =
                on
                        ? entities.createQuery("delete from Order o")
                        : entities.createQuery("delete from Customer c");
        query.executeUpdate();
    }

    public void lost() {
        Map<String, Query> queries = new HashMap<>();
        queries.put("all", entities.createQuery("delete from Order o"));
        queries.get("all").executeUpdate();
    }

    public void eachOfList() {
        List.of(entities.createQuery("delete from Order o")).forEach(Query::executeUpdate);
    }

    public void referred() {
        Runnable run = entities.createQuery("delete from Order o")::executeUpdate;
        run.run();
    }

    public void createdInTransaction() {
        transactions
                .execute(status -> entities.createQuery("delete from Order o"))
                .executeUpdate();
    }

    public void criteria() {
        CriteriaDelete<Order> delete =
                entities.getCriteriaBuilder().createCriteriaDelete(Order.class);
        Query query = entities.createQuery(delete);
        if (on) {
            query.executeUpdate();
        }
    }

    public void criteriaOfStore() {
        store.clear();
    }

    public void criteriaNeverExecuted() {
        entities.createQuery(entities.getCriteriaBuilder().createCriteriaDelete(Order.class));
    }

    private Query create(String jpql) {
        return entities.createQuery(jpql);
    }

    private void execute(Query query) {
        query.executeUpdate();
    }

    private void executeIfOn(Query query) {
        if (on) {
            execute(query);
        }
    }
}
