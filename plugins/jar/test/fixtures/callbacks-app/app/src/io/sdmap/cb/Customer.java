// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.Entity;
import jakarta.persistence.ExcludeSuperclassListeners;
import jakarta.persistence.Id;
import org.hibernate.envers.Audited;

/**
 * A customer: inherits touch() from Stamped, but not Stamped's listeners;
 * audited, so saving an order must not name its audit table; renamed()
 * runs before an update, as orm.xml says.
 */
@Entity
@Audited
@ExcludeSuperclassListeners
public class Customer extends Stamped {
    @Id
    private long id;

    private String name;

    /** A callback that only orm.xml names. */
    void renamed() {}
}
