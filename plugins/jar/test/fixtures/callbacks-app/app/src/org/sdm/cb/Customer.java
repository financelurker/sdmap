// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.cb;

import jakarta.persistence.Entity;
import jakarta.persistence.ExcludeSuperclassListeners;
import jakarta.persistence.Id;

/** A customer: inherits touch() from Stamped, but not Stamped's listeners. */
@Entity
@ExcludeSuperclassListeners
public class Customer extends Stamped {
    @Id
    private long id;

    private String name;
}
