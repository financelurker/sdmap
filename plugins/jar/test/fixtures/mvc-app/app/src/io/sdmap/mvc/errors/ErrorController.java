// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.errors;

import jakarta.validation.Valid;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Optional;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.client.RestClient;
import org.springframework.web.server.ResponseStatusException;

/** Endpoints with one way each to end with an error, or with none. */
@RestController
public class ErrorController {
    private final Finder finder;
    private final JdbcTemplate jdbc;

    public ErrorController(Finder finder, JdbcTemplate jdbc) {
        this.finder = finder;
        this.jdbc = jdbc;
    }

    @GetMapping("/errors/plain")
    public String plain() {
        return "ok";
    }

    @GetMapping("/errors/math")
    public String math() {
        int a = 2;
        return "" + (a + 1);
    }

    @GetMapping("/errors/ownthrow")
    public String ownthrow(@RequestParam(required = false) String x) {
        if (x != null) {
            throw new Missing("m");
        }
        return "ok";
    }

    @GetMapping("/errors/owndeep")
    public String owndeep(@RequestParam(required = false) String x) {
        finder.find(x);
        return "ok";
    }

    @GetMapping("/errors/caught")
    public String caught(@RequestParam(required = false) String x) {
        try {
            finder.find(x);
        } catch (Missing e) {
            return "none";
        }
        return "ok";
    }

    @GetMapping("/errors/caughtall")
    public String caughtall(@RequestParam(required = false) String x) {
        try {
            finder.find(x);
        } catch (Exception e) {
            return "none";
        }
        return "ok";
    }

    @GetMapping("/errors/wrapped")
    public String wrapped(@RequestParam(required = false) String x) {
        try {
            finder.find(x);
        } catch (Missing e) {
            throw new Closed(e);
        }
        return "ok";
    }

    @GetMapping("/errors/iae")
    public String iae(@RequestParam(required = false) String x) {
        if (x != null) {
            throw new IllegalArgumentException("m");
        }
        return "ok";
    }

    @GetMapping("/errors/ise")
    public String ise(@RequestParam(required = false) String x) {
        if (x != null) {
            throw new IllegalStateException("m");
        }
        return "ok";
    }

    @GetMapping("/errors/uoe")
    public String uoe(@RequestParam(required = false) String x) {
        if (x != null) {
            throw new UnsupportedOperationException();
        }
        return "ok";
    }

    @GetMapping("/errors/parse")
    public String parse(@RequestParam(required = false) String x) {
        return "" + Integer.parseInt(x == null ? "1" : x);
    }

    @GetMapping("/errors/opt")
    public String opt(@RequestParam(required = false) String x) {
        return Optional.ofNullable(x == null ? "1" : null).orElseThrow();
    }

    @GetMapping("/errors/optown")
    public String optown(@RequestParam(required = false) String x) {
        return Optional.ofNullable(x == null ? "1" : null).orElseThrow(() -> new Missing("a"));
    }

    @GetMapping("/errors/jdbcr")
    public String jdbcr() {
        return "" + jdbc.queryForObject("select count(*) from entries", Integer.class);
    }

    @GetMapping("/errors/jdbcw")
    public String jdbcw(@RequestParam(required = false) String x) {
        jdbc.update("insert into entries values (?)", x);
        return "ok";
    }

    @GetMapping("/errors/typed")
    public String typed(@RequestParam(defaultValue = "1") int n) {
        return "" + n;
    }

    @GetMapping("/errors/path/{n}")
    public String path(@PathVariable int n) {
        return "" + n;
    }

    @GetMapping("/errors/req")
    public String req(@RequestParam String n) {
        return n;
    }

    @PostMapping("/errors/valid")
    public String valid(@Valid @RequestBody Entry entry) {
        return entry.text();
    }

    @PostMapping("/errors/bodyonly")
    public String bodyonly(@RequestBody Entry entry) {
        return entry.text();
    }

    @GetMapping("/errors/io")
    public String io(@RequestParam(required = false) String x) throws IOException {
        return x == null ? "ok" : Files.readString(Path.of("/nope"));
    }

    @GetMapping("/errors/rest")
    public String rest() {
        return RestClient.create().get().uri("http://localhost:1/x").retrieve().body(String.class);
    }

    @GetMapping("/errors/rse")
    public String rse(@RequestParam(required = false) String x) {
        if (x != null) {
            throw new ResponseStatusException(HttpStatus.GONE);
        }
        return "ok";
    }

    @GetMapping("/errors/npe")
    public String npe(@RequestParam(required = false) String x) {
        return x.trim();
    }
}
