// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.EntityManager;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

/** Hands statements on to methods that run them, surely or not. */
@Service
public class Statements {
    private final JdbcTemplate jdbc;
    private final EntityManager entities;
    private final Runner runner;
    private final Cleaner cleaner;
    private boolean on;

    public Statements(
            JdbcTemplate jdbc, EntityManager entities, Runner runner, Cleaner cleaner) {
        this.jdbc = jdbc;
        this.entities = entities;
        this.runner = runner;
        this.cleaner = cleaner;
    }

    public void sure() {
        run("delete from order_log");
    }

    public void possible() {
        runIfOn("delete from order_log");
    }

    public void sureOnce() {
        runIfOn("delete from order_log");
        jdbc.update("delete from order_log");
    }

    public void possibleTwice() {
        runIfOn("delete from order_log");
        if (on) {
            jdbc.update("delete from order_log");
        }
    }

    public void sureQuery() {
        query("delete from Order o");
    }

    public void possibleQuery() {
        queryIfOn("delete from Order o");
    }

    public void sureBean() {
        runner.run("delete from order_log");
    }

    public void possibleObject(Runner given) {
        given.run("delete from order_log");
    }

    public void possibleBean() {
        cleaner.clean("delete from order_log");
    }

    public void possibleSubclass(JdbcRunner given) {
        given.run("delete from order_log");
    }

    public void anonymous() {
        possibleSubclass(
                new JdbcRunner(jdbc) {
                    @Override
                    public void run(String sql) {}
                });
    }

    public void sureChoice(boolean log) {
        run(log ? "delete from order_log" : "select 1");
        run("delete from order_log");
    }

    public void possibleChoice(boolean log) {
        run(log ? "delete from order_log" : "select 1");
        if (on) {
            run("delete from order_log");
        }
    }

    private void run(String sql) {
        jdbc.update(sql);
    }

    private void runIfOn(String sql) {
        if (on) {
            run(sql);
        }
    }

    private void query(String jpql) {
        entities.createQuery(jpql).executeUpdate();
    }

    private void queryIfOn(String jpql) {
        if (on) {
            query(jpql);
        }
    }
}
