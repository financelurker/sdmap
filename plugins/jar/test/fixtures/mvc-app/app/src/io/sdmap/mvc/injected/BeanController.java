// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.Callable;
import java.util.function.BiFunction;
import java.util.function.BinaryOperator;
import java.util.function.DoubleSupplier;
import java.util.function.Function;
import java.util.function.IntConsumer;
import java.util.function.IntSupplier;
import java.util.function.LongSupplier;
import java.util.function.LongUnaryOperator;
import java.util.function.Supplier;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.context.ApplicationContext;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/** Calls the beans of {@link Beans}, each endpoint another one. */
@RestController
public class BeanController {
    @Autowired
    Function<String, String> function;

    @Autowired
    Callable<String> chained;

    @Autowired
    Map<String, IntSupplier> all;

    @Autowired
    LongUnaryOperator operator;

    @Autowired
    LongSupplier preferred;

    @Autowired
    BiFunction<String, Integer, String> generic;

    @Autowired
    DoubleSupplier byProfile;

    @Autowired
    BinaryOperator<String> either;

    @Autowired
    IntConsumer counter;

    @Autowired
    BlockingQueue<String> orders;

    @Autowired
    ApplicationContext context;

    private final Runnable cleanUp;
    private Supplier<Integer> supplier;

    BeanController(@Qualifier("cleanUp") Runnable cleanUp) {
        this.cleanUp = cleanUp;
    }

    @Autowired
    void setSupplier(Supplier<Integer> supplier) {
        this.supplier = supplier;
    }

    @GetMapping("/beans/field")
    public String field() {
        return function.apply("a");
    }

    @GetMapping("/beans/constructor")
    public void constructor() {
        cleanUp.run();
    }

    @GetMapping("/beans/setter")
    public int setter() {
        return supplier.get();
    }

    @GetMapping("/beans/chain")
    public String chain() throws Exception {
        return chained.call();
    }

    @GetMapping("/beans/map")
    public int map() {
        return all.get("inMap").getAsInt();
    }

    @GetMapping("/beans/passed")
    public long passed() {
        return apply(operator);
    }

    private long apply(LongUnaryOperator given) {
        return given.applyAsLong(1);
    }

    @GetMapping("/beans/primary")
    public long primary() {
        return preferred.getAsLong();
    }

    @GetMapping("/beans/generic")
    public String generic() {
        return generic.apply("a", 1);
    }

    @GetMapping("/beans/profile")
    public double profile() {
        return byProfile.getAsDouble();
    }

    @GetMapping("/beans/either")
    public String either() {
        return either.apply("a", "b");
    }

    @GetMapping("/beans/component")
    public void component() {
        counter.accept(1);
    }

    @GetMapping("/beans/queue")
    public void queue() {
        orders.add("a");
    }

    @GetMapping("/beans/named")
    public void named() {
        context.getBean("named", Runnable.class).run();
    }
}
