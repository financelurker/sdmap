// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.shop.order;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.jpa.repository.query.Procedure;

/** Orders through Spring Data: derived, JPQL and native queries, and a procedure. */
public interface OrderRepository extends JpaRepository<PurchaseOrder, Long> {
    List<PurchaseOrder> findByStatus(String status);

    long countByStatus(String status);

    @Modifying
    @Query("delete from PurchaseOrder o where o.status = 'done'")
    int deleteDone();

    @Query(value = "SELECT count(*) FROM shop.order_audit", nativeQuery = true)
    long auditEntries();

    @Procedure("shop.archive_orders")
    void archive();
}
