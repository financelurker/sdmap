// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

/** A line of the order log, which the order listener writes. */
@Entity
@Table(name = "order_log")
public class OrderLog {
    @Id
    private long id;

    private String text;
}
