// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.used;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.stream.Stream;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import reactor.core.publisher.Mono;

/** Endpoints that each write to a table of their name in code that something else runs, or not. */
@RestController
public class UsedController {
    private final Store store;
    private final JdbcTemplate jdbc;
    private final List<Mono<String>> later = new ArrayList<>();

    public UsedController(Store store, JdbcTemplate jdbc) {
        this.store = store;
        this.jdbc = jdbc;
    }

    @GetMapping("/used/given")
    public String given() {
        Optional.of("a").ifPresent(x -> jdbc.update("insert into given values (1)"));
        return "ok";
    }

    @GetMapping("/used/missing")
    public String missing() {
        Optional.of("a").orElseGet(() -> {
            jdbc.update("insert into missing values (1)");
            return "b";
        });
        return "ok";
    }

    @GetMapping("/used/elements")
    public String elements() {
        List.of(1, 2).forEach(x -> jdbc.update("insert into elements values (1)"));
        return "ok";
    }

    @GetMapping("/used/streamed")
    public String streamed() {
        Stream.of(1).map(x -> {
            jdbc.update("insert into streamed values (1)");
            return x;
        }).toList();
        return "ok";
    }

    @GetMapping("/used/unfinished")
    public String unfinished() {
        Stream.of(1).map(x -> {
            jdbc.update("insert into unfinished values (1)");
            return x;
        });
        return "ok";
    }

    @GetMapping("/used/filtered")
    public String filtered() {
        Stream.of(1).filter(x -> x > 0).forEach(x -> jdbc.update("insert into filtered values (1)"));
        return "ok";
    }

    @GetMapping("/used/blocked")
    public String blocked() {
        Mono.just(1).doOnNext(x -> jdbc.update("insert into blocked values (1)")).block();
        return "ok";
    }

    @GetMapping("/used/unstarted")
    public String unstarted() {
        Mono.just(1).doOnNext(x -> jdbc.update("insert into unstarted values (1)"));
        return "ok";
    }

    @GetMapping("/used/failed")
    public String failed() {
        Mono.just(1).onErrorResume(e -> {
            jdbc.update("insert into failed values (1)");
            return Mono.just(2);
        }).block();
        return "ok";
    }

    @GetMapping("/used/answered")
    public Mono<String> answered() {
        return Mono.just("a").doOnNext(x -> jdbc.update("insert into answered values (1)"));
    }

    @GetMapping("/used/returned")
    public Mono<String> returned() {
        return store.returned();
    }

    @GetMapping("/used/mapped")
    public Mono<String> mapped() {
        return store.mapped().map(x -> x + "!");
    }

    @GetMapping("/used/chained")
    public Mono<String> chained() {
        return Mono.just(1).flatMap(x -> store.handedOn());
    }

    @GetMapping("/used/ignored")
    public Mono<String> ignored() {
        store.ignored();
        return Mono.just("a");
    }

    @GetMapping("/used/waited")
    public String waited() {
        store.waited().block();
        return "ok";
    }

    @GetMapping("/used/unknown")
    public String unknown() {
        later.add(store.unknown());
        return "ok";
    }

    @GetMapping("/used/twice")
    public String twice() {
        store.twice();
        return "ok";
    }

    @GetMapping("/used/twiceUsed")
    public String twiceUsed() {
        store.twice().block();
        return "ok";
    }

    @GetMapping("/used/read")
    public String read() {
        store.read().toList();
        return "ok";
    }

    @GetMapping("/used/unread")
    public String unread() {
        store.unread();
        return "ok";
    }
}
