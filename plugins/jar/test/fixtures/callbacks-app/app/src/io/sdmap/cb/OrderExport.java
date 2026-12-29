// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Stores an order and writes a file: no transaction holds the file back. */
@Service
public class OrderExport {
    private final EntityManager entities;

    public OrderExport(EntityManager entities) {
        this.entities = entities;
    }

    @Transactional
    public void export(Order order) throws IOException {
        entities.persist(order);
        Files.writeString(Path.of("/var/export/orders.csv"), "exported");
    }
}
