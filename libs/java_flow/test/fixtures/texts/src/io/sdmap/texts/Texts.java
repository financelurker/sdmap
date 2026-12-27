// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;

/** Passes texts to {@link #send} in the ways that plain Java offers. */
class Texts extends Base {
    private final List<String> added = new ArrayList<>();
    private final Port port = new Impl();
    private String held;
    private String configured = "default";

    Texts(String host) {
        super(host);
        this.held = "held";
        added.add("added-a");
        added.add("added-b");
    }

    static Texts create() {
        return new Texts("host");
    }

    static void send(String text) {
        System.out.println(text);
    }

    void direct() {
        send("direct");
    }

    void helper() {
        help("helper");
    }

    private void help(String text) {
        send(text);
    }

    void captured() {
        String text = "captured";
        later(() -> send(text));
        inLambda("captured by caller");
    }

    private void inLambda(String text) {
        later(() -> send("in lambda " + text));
    }

    private void later(Runnable job) {
        job.run();
    }

    void branch(boolean flag) {
        String text = flag ? "a" : "b";
        send("branch " + text + "!");
    }

    void optional(boolean flag, boolean other) {
        StringBuilder text = new StringBuilder("select");
        if (flag) {
            text.append(" where");
        }
        if (other) {
            text.append(" order");
        }
        send(text.toString());
    }

    void early(boolean flag) {
        String text = "late";
        if (flag) {
            text = "early";
            throw new IllegalStateException(text);
        }
        send(text);
    }

    void switched(int n) {
        String text = null;
        switch (n) {
            case 1:
                text = "one";
                break;
            case 2:
                text = "two";
                break;
            default:
                text = "many";
        }
        send(text);
    }

    void caught() {
        String text;
        try {
            text = "tried";
            direct();
        } catch (IllegalStateException e) {
            text = "caught";
        }
        send(text);
    }

    void returned() {
        send(make("returned"));
    }

    private String make(String name) {
        return "made " + name;
    }

    void field() {
        send(held);
    }

    void configured() {
        send(configured);
    }

    void inherited() {
        send(host + "/x");
        sendFromBase("inherited");
    }

    void loop() {
        for (String text : List.of("loop-a", "loop-b")) {
            send(text);
        }
    }

    void array() {
        for (String text : new String[] {"array-a", "array-b"}) {
            send(text);
        }
    }

    void each() {
        List.of("each-a", "each-b").forEach(Texts::send);
        List.of("each-c").forEach(text -> send("lambda " + text));
    }

    void collected() {
        for (String text : added) {
            send(text);
        }
    }

    void listed() {
        sendAll(List.of("listed-a", "listed-b"));
    }

    private void sendAll(List<String> texts) {
        for (String text : texts) {
            send(text);
        }
    }

    void supplied() {
        sendSupplied(() -> "supplied");
    }

    private void sendSupplied(Supplier<String> text) {
        send(text.get());
    }

    void dispatched() {
        port.go("port");
        send(port.name());
    }

    void referred() {
        List.of("printed-a", "printed-b").forEach(System.out::println);
    }

    void typed() {
        find(Texts.class);
        findAll(Base.class);
    }

    private void findAll(Class<?> type) {
        find(type);
    }

    static void find(Class<?> type) {
    }

    void ownType() {
        find(type());
    }

    Class<?> type() {
        return Port.class;
    }

    void recursive() {
        send(again("x"));
    }

    private String again(String text) {
        return text.length() > 9 ? text : again(text + "x");
    }

    void unknown(String text) {
        send("unknown " + System.getProperty("x"));
        send(text);
    }

    private void stop() {
        throw new IllegalStateException();
    }

    void stopped() {
        send("runs");
        stop();
        send("behind a throw");
    }

    void otherCatch() {
        try {
            throw new IllegalStateException();
        } catch (IllegalArgumentException e) {
            send("never runs");
        } catch (IllegalStateException e) {
            send("caught it");
        }
    }

    static void otherCatchPrint() {
        try {
            throw new IllegalStateException();
        } catch (IllegalArgumentException e) {
            System.out.println("never printed");
        } catch (IllegalStateException e) {
            System.out.println("printed");
        }
    }

    interface Port {
        void go(String text);

        String name();
    }

    static class Impl implements Port {
        public void go(String text) {
            send(text);
        }

        public String name() {
            return "port name";
        }
    }
}
