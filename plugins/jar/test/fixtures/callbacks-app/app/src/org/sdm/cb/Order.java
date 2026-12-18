// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.cb;

import jakarta.persistence.Entity;
import jakarta.persistence.EntityListeners;
import jakarta.persistence.Id;
import jakarta.persistence.PostLoad;
import jakarta.persistence.PrePersist;
import jakarta.persistence.Table;
import org.hibernate.envers.Audited;

/** An order: numbered before it is stored, listened to, and audited by Envers. */
@Entity
@Table(name = "orders")
@Audited
@EntityListeners(OrderListener.class)
public class Order extends Stamped {
    @Id
    private long id;

    private String status;

    private transient boolean fresh;

    @PrePersist
    void number() {
        status = "new";
    }

    @PostLoad
    void loaded() {
        fresh = false;
    }

    public String getStatus() {
        return status;
    }
}
