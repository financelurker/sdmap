// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.aop.repo;

import org.springframework.stereotype.Repository;

/** Storage of orders. */
@Repository
public class OrderRepository {
    public void save(String id) {
    }

    public String findAll() {
        return "";
    }
}
