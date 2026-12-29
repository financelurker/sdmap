// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import java.util.List;
import org.springframework.jdbc.core.JdbcOperations;
import org.springframework.stereotype.Service;

/** Statements of which the code knows only a part. */
@Service
public class OpenStatements {
    private final JdbcOperations jdbc;
    private final EntityManager entities;

    public OpenStatements(JdbcOperations jdbc, EntityManager entities) {
        this.jdbc = jdbc;
        this.entities = entities;
    }

    /** The condition is open, the table is not. */
    public List<?> where(String where) {
        return jdbc.queryForList("select * from order_log where " + where);
    }

    public void table(String table) {
        jdbc.update("delete from " + table);
    }

    public List<?> join(String table) {
        return jdbc.queryForList("select * from orders o join " + table + " t on t.id = o.id");
    }

    /** `order_log` ends so. */
    public void prefix(String prefix) {
        jdbc.update("delete from " + prefix + "LOG");
    }

    /** No table begins so. */
    public void year(int year) {
        jdbc.update("delete from archive_" + year);
    }

    public void schema(String schema) {
        jdbc.update("delete from " + schema + ".order_log");
    }

    public void whole(String sql) {
        jdbc.update(sql);
    }

    /** The callback has the SQL, not this call. */
    public String callback() {
        return jdbc.execute(connection -> connection.toString());
    }

    public void nativeTable(String table) {
        entities.createNativeQuery("delete from " + table).executeUpdate();
    }

    public void nativePrefix(String prefix) {
        entities.createNativeQuery("delete from " + prefix + "log").executeUpdate();
    }

    /** Hibernate puts the schema there. */
    public void nativeSchema() {
        entities.createNativeQuery("delete from {h-schema}order_log").executeUpdate();
    }

    public void entity(String name) {
        entities.createQuery("delete from " + name).executeUpdate();
    }

    /** `Customer` begins so. */
    public void entityPart(String kind) {
        entities.createQuery("delete from Cust" + kind).executeUpdate();
    }
}
