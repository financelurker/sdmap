// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

import java.util.concurrent.BlockingQueue;
import java.util.concurrent.Callable;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.function.BiFunction;
import java.util.function.BinaryOperator;
import java.util.function.DoubleSupplier;
import java.util.function.Function;
import java.util.function.IntSupplier;
import java.util.function.LongSupplier;
import java.util.function.LongUnaryOperator;
import java.util.function.Supplier;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.context.annotation.Profile;
import org.springframework.jdbc.core.JdbcTemplate;

/** Beans whose types are the JDK's. What each does shows only its code. */
@Configuration
public class Beans {
    @Bean
    Function<String, String> function(JdbcTemplate jdbc) {
        return s -> {
            jdbc.update("insert into b_field values (1)");
            return s;
        };
    }

    @Bean
    Runnable cleanUp(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_constructor values (1)");
    }

    /** Spring puts another bean into this one, which runs it. */
    @Bean
    Callable<String> chained(@Qualifier("cleanUp") Runnable first) {
        return () -> {
            first.run();
            return "ok";
        };
    }

    @Bean
    Runnable named(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_named values (1)");
    }

    @Bean
    Supplier<Integer> supplier(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_setter values (1)");
    }

    @Bean
    IntSupplier inMap(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_map values (1)");
    }

    @Bean
    LongUnaryOperator passed(JdbcTemplate jdbc) {
        return i -> jdbc.update("insert into b_passed values (1)");
    }

    @Bean
    @Primary
    LongSupplier primary(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_primary values (1)");
    }

    @Bean
    LongSupplier secondary(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_never values (1)");
    }

    @Bean
    BiFunction<String, Integer, String> generic(JdbcTemplate jdbc) {
        return (x, y) -> {
            jdbc.update("insert into b_generic values (1)");
            return x;
        };
    }

    @Bean
    BiFunction<Integer, String, String> otherGeneric(JdbcTemplate jdbc) {
        return (x, y) -> {
            jdbc.update("insert into b_never values (1)");
            return y;
        };
    }

    @Bean
    @Profile("cloud")
    DoubleSupplier inCloud(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_cloud values (1)");
    }

    @Bean
    @Profile("!cloud")
    DoubleSupplier onSite(JdbcTemplate jdbc) {
        return () -> jdbc.update("insert into b_site values (1)");
    }

    @Bean
    BinaryOperator<String> either(JdbcTemplate jdbc, @Value("${shop.on:true}") boolean on) {
        if (on) {
            return (x, y) -> {
                jdbc.update("insert into b_on values (1)");
                return x;
            };
        }
        return (x, y) -> {
            jdbc.update("insert into b_off values (1)");
            return y;
        };
    }

    @Bean
    BlockingQueue<String> orders() {
        return new LinkedBlockingQueue<>();
    }

    @Bean
    String table() {
        return "v_bean";
    }

    @Bean
    Tables tables(@Value("${shop.parameter}") String name) {
        return new Tables(name);
    }
}
