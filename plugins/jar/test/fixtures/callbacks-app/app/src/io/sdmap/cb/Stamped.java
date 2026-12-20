// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityListeners;
import jakarta.persistence.MappedSuperclass;
import jakarta.persistence.PreUpdate;
import org.springframework.data.jpa.domain.support.AuditingEntityListener;

/** Fields every entity has: Spring Data fills in who changed it, touch() when. */
@MappedSuperclass
@EntityListeners(AuditingEntityListener.class)
public abstract class Stamped {
    protected long updatedAt;

    @PreUpdate
    void touch() {
        updatedAt = System.nanoTime();
    }
}
