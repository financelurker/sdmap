// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** Writes to tables whose names come from the configuration. */
@RestController
public class ValueController {
    @Autowired
    JdbcTemplate jdbc;

    @Value("${shop.field}")
    String field;

    @Value("${shop.absent:v_default}")
    String preset;

    @Value("v_${shop.part}")
    String joined;

    @Value("${shop.statement}")
    String statement;

    @Value("${shop.nowhere}")
    String nowhere;

    @Autowired
    @Qualifier("table")
    String bean;

    @Autowired
    Environment environment;

    @Autowired
    ShopSettings settings;

    @Autowired
    Tables tables;

    private String set;

    @Value("${shop.setter}")
    void setSet(String set) {
        this.set = set;
    }

    @GetMapping("/values/field")
    public void field() {
        write(field);
    }

    @GetMapping("/values/setter")
    public void setter() {
        jdbc.update("insert into " + set + " values (1)");
    }

    @GetMapping("/values/default")
    public void preset() {
        jdbc.update("insert into " + preset + " values (1)");
    }

    @GetMapping("/values/joined")
    public void joined() {
        jdbc.update("insert into " + joined + " values (1)");
    }

    @GetMapping("/values/statement")
    public void statement() {
        jdbc.update(statement);
    }

    @GetMapping("/values/bean")
    public void bean() {
        jdbc.update("insert into " + bean + " values (1)");
    }

    @GetMapping("/values/environment")
    public void environment() {
        jdbc.update("insert into " + environment.getProperty("shop.environment") + " values (1)");
    }

    @GetMapping("/values/properties")
    public void properties() {
        jdbc.update("insert into " + settings.getProperties() + " values (1)");
    }

    @GetMapping("/values/parameter")
    public void parameter() {
        jdbc.update("insert into " + tables.name + " values (1)");
    }

    /** The JAR does not say which table. */
    @GetMapping("/values/nowhere")
    public void nowhere() {
        jdbc.update("insert into " + nowhere + " values (1)");
    }

    private void write(String table) {
        jdbc.update("insert into " + table + " values (1)");
    }
}
