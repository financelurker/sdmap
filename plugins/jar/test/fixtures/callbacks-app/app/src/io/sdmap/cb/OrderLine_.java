// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.metamodel.SingularAttribute;

/** What a persistence provider generates for the code to name fields by. */
public abstract class OrderLine_ {
    public static volatile SingularAttribute<OrderLine, Order> order;
}
