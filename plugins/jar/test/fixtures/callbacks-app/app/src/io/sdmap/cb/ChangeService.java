// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Changes orders without a save: JPA stores what changed when the
 * transaction ends. The names say what is changed, or why nothing is
 * stored.
 */
@Service
public class ChangeService {
    private final OrderRepository orders;
    private final EntityManager entities;
    private final TransactionTemplate template;
    private final OrderClerk clerk;

    public ChangeService(
            OrderRepository orders,
            EntityManager entities,
            TransactionTemplate template,
            OrderClerk clerk) {
        this.orders = orders;
        this.entities = entities;
        this.template = template;
        this.clerk = clerk;
    }

    @Transactional
    public void setter(long id) {
        orders.findById(id).orElseThrow().setStatus("paid");
    }

    @Transactional
    public void loop() {
        for (Order order : orders.findByStatus("new")) {
            order.setStatus("paid");
        }
    }

    @Transactional
    public void lambda(long id) {
        orders.findById(id).ifPresent(order -> order.setStatus("paid"));
    }

    @Transactional
    public void otherBean(long id) {
        clerk.pay(entities.find(Order.class, id));
    }

    @Transactional
    public void loadedElsewhere(long id) {
        clerk.load(id).setStatus("paid");
    }

    @Transactional
    public void branch(long id, boolean paid) {
        Order order = entities.find(Order.class, id);
        if (paid) {
            order.setStatus("paid");
        }
    }

    @Transactional
    public void lineOf(long id) {
        orders.findById(id).orElseThrow().getLines().get(0).setPrice(2);
    }

    @Transactional
    public void lineAdded(long id) {
        orders.findById(id).orElseThrow().getLines().add(new OrderLine());
    }

    @Transactional
    public void linesRemoved(long id) {
        orders.findById(id).orElseThrow().getLines().clear();
    }

    @Transactional
    public void persisted() {
        Order order = new Order();
        entities.persist(order);
        order.setStatus("paid");
    }

    public void inTemplate(long id) {
        template.executeWithoutResult(status -> entities.find(Order.class, id).setStatus("paid"));
    }

    /** The status is part of what the save writes. */
    @Transactional
    public void saved(long id) {
        Order order = orders.findById(id).orElseThrow();
        order.setStatus("paid");
        orders.save(order);
    }

    /** Only possible: the order is detached if it is stale. */
    @Transactional
    public void detached(long id, boolean stale) {
        Order order = entities.find(Order.class, id);
        if (stale) {
            entities.detach(order);
        }
        order.setStatus("paid");
    }

    /** Only possible: some callers have no transaction. */
    public void sometimes(long id) {
        orders.findById(id).orElseThrow().setStatus("paid");
    }

    @Transactional
    public void callsSometimes(long id) {
        sometimes(id);
    }

    public void alsoCallsSometimes(long id) {
        sometimes(id);
    }

    public void noTransaction(long id) {
        orders.findById(id).orElseThrow().setStatus("paid");
    }

    @Transactional(readOnly = true)
    public void readOnly(long id) {
        orders.findById(id).orElseThrow().setStatus("paid");
    }

    @Transactional
    public void neverStored() {
        new Order().setStatus("paid");
    }

    @Transactional
    public void noColumn(long id) {
        orders.findById(id).orElseThrow().refresh();
    }

    /** The transaction that loads the order has ended before the change. */
    @Transactional
    public void loadedInOther(long id) {
        clerk.loadAlone(id).setStatus("paid");
    }

    /** Not in a transaction: the call does not pass the proxy. */
    public void ownCall(long id) {
        ownTransaction(id);
    }

    /** Only possible: ownCall runs it without a transaction. */
    @Transactional
    public void ownTransaction(long id) {
        orders.findById(id).orElseThrow().setStatus("paid");
    }

    /** Only possible: an exception that leaves the transaction undoes it. */
    @Transactional
    public void failed(long id) {
        orders.findById(id).orElseThrow().setStatus("failed");
        throw new IllegalStateException();
    }
}
