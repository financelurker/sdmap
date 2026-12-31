// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import java.util.List;
import java.util.Optional;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Uses what associations hold: JPA loads it then, if it is not there yet. It also
 * loads and removes what belongs to an object that is removed.
 */
@Service
@Transactional
public class LoadingService {
    private final OrderRepository orders;
    private final EntityManager entities;

    public LoadingService(OrderRepository orders, EntityManager entities) {
        this.orders = orders;
        this.entities = entities;
    }

    public int lines(long id) {
        return orders.findById(id).orElseThrow().getLines().size();
    }

    /** Only the first of the calls loads the lines. */
    public OrderLine linesTwice(long id) {
        List<OrderLine> lines = orders.findById(id).orElseThrow().getLines();
        if (lines.isEmpty()) {
            return null;
        }
        return lines.get(0);
    }

    public boolean tagged(long id) {
        return entities.find(Customer.class, id).getTags().add("new");
    }

    public String lastStatus(long id) {
        return entities.find(Customer.class, id).getLast().getStatus();
    }

    /** The key is in the table of the customer. */
    public long lastId(long id) {
        return entities.find(Customer.class, id).getLast().getId();
    }

    public String handedOn(long id) {
        return statusOf(entities.find(Customer.class, id).getLast());
    }

    public Optional<String> mapped(long id) {
        return Optional.ofNullable(entities.find(Customer.class, id).getLast())
                .map(order -> order.getStatus());
    }

    /** New: there is nothing to load. */
    public int created() {
        Order order = new Order();
        entities.persist(order);
        return order.getLines().size();
    }

    public void removed(long id) {
        entities.remove(entities.find(Order.class, id));
    }

    public void removedByQuery() {
        entities.remove(
                entities.createQuery("select o from Order o", Order.class).getSingleResult());
    }

    public void removedByRepository(long id) {
        orders.deleteById(id);
    }

    /** Past the life of the objects, but their tags go as well. */
    public void removedAtOnce() {
        entities.createQuery("delete from Customer c where c.last.status = 'new'").executeUpdate();
    }

    public Order referred(long id) {
        return entities.getReference(Order.class, id);
    }

    private String statusOf(Order order) {
        return order.getStatus();
    }
}
