// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.used;

import java.util.stream.Stream;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import reactor.core.publisher.Mono;

/** Gives back what stores something once it is used. */
@Service
public class Store {
    private final JdbcTemplate jdbc;

    public Store(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public Mono<String> returned() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into returned values (1)");
                    return "ok";
                });
    }

    public Mono<String> mapped() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into mapped values (1)");
                    return "ok";
                });
    }

    public Mono<String> chained() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into chained values (1)");
                    return "ok";
                });
    }

    public Mono<String> ignored() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into ignored values (1)");
                    return "ok";
                });
    }

    public Mono<String> waited() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into waited values (1)");
                    return "ok";
                });
    }

    public Mono<String> unknown() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into unknown values (1)");
                    return "ok";
                });
    }

    public Mono<String> twice() {
        return Mono.fromCallable(
                () -> {
                    jdbc.update("insert into twice values (1)");
                    return "ok";
                });
    }

    public Mono<String> handedOn() {
        return chained().map(x -> x + "!");
    }

    public Stream<String> read() {
        return Stream.of("a").peek(
                x -> {
                    jdbc.update("insert into read values (1)");
                });
    }

    public Stream<String> unread() {
        return Stream.of("a").peek(
                x -> {
                    jdbc.update("insert into unread values (1)");
                });
    }
}
