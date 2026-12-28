// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import java.util.List;
import java.util.Map;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** Another team creates its tables: only the SQL here names them. */
@Service
public class Invoices {
    private final JdbcTemplate db;

    public Invoices(JdbcTemplate db) {
        this.db = db;
    }

    public void add(long id) {
        db.update("insert into invoice (id, status) values (?, 'NEW')", id);
    }

    /** Reads `crm.customer`, which schema.sql creates, by its name. */
    public List<Map<String, Object>> find() {
        return db.queryForList(
                "select i.id, c.city, a.paid from Invoice i join customer c on c.id = i.customer"
                        + " left join account a on a.customer = c.id");
    }

    public void archive() {
        db.update("insert into archive.invoice (id) select id from invoice where status = 'PAID'");
    }

    public void cleanUp() {
        db.update("delete from archive.invoice");
    }

    public void settle() {
        db.update("update i set status = 'PAID' from invoice i join purchase p on p.id = i.purchase");
    }

    /** `recent` is no table. */
    public List<Map<String, Object>> recent() {
        return db.queryForList(
                "with recent as (select * from invoice) select * from recent");
    }

    /** `created` is a column. */
    public List<Map<String, Object>> years() {
        return db.queryForList("select extract(year from created) from invoice");
    }

    public Integer next() {
        return db.queryForObject("select 1 from dual", Integer.class);
    }

    /** One table for each year; the map does not know which. */
    public List<Map<String, Object>> ofYear(int year) {
        return db.queryForList("select * from invoice_" + year);
    }
}
