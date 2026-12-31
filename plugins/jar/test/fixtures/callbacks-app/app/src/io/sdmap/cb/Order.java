// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.CascadeType;
import jakarta.persistence.Entity;
import jakarta.persistence.EntityListeners;
import jakarta.persistence.Id;
import jakarta.persistence.OneToMany;
import jakarta.persistence.PostLoad;
import jakarta.persistence.PrePersist;
import jakarta.persistence.Table;
import java.util.ArrayList;
import java.util.List;
import org.hibernate.envers.Audited;

/**
 * An order: numbered before it is stored, listened to, audited by Envers,
 * and stored and removed with its lines.
 */
@Entity
@Table(name = "orders")
@Audited
@EntityListeners(OrderListener.class)
public class Order extends Stamped {
    @Id
    private long id;

    private String status;

    @OneToMany(mappedBy = "order", cascade = CascadeType.ALL, orphanRemoval = true)
    private List<OrderLine> lines = new ArrayList<>();

    private transient boolean fresh;

    @PrePersist
    void number() {
        status = "new";
    }

    @PostLoad
    void loaded() {
        fresh = false;
    }

    long getId() {
        return id;
    }

    public String getStatus() {
        return status;
    }

    void setStatus(String status) {
        this.status = status;
    }

    List<OrderLine> getLines() {
        return lines;
    }

    void refresh() {
        fresh = true;
    }
}
