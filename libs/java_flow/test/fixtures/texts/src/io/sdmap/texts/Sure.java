// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

import java.util.List;

/** Texts that methods hand on to `println`, surely or not. */
class Sure {
    interface Port {
        void one(String text);

        void all(String text);
    }

    static class Printer implements Port {
        public void one(String text) {
            System.out.println(text);
        }

        public void all(String text) {
            System.out.println(text);
        }
    }

    static class Twice extends Printer {
        @Override
        public void all(String text) {
            System.out.println(text);
            System.out.println(text);
        }
    }

    static class Silent extends Printer {
        @Override
        public void one(String text) {}
    }

    abstract static class Template {
        void start() {
            step("start");
        }

        abstract void step(String text);
    }

    static class Steps extends Template {
        void step(String text) {
            System.out.println(text);
        }
    }

    boolean on;
    Port all;
    Port some;
    Port other;

    void plain() {
        print("plain");
    }

    void print(String text) {
        System.out.println(text);
    }

    void condition() {
        ifOn("condition");
    }

    void ifOn(String text) {
        if (on) {
            System.out.println(text);
        }
    }

    void deepBelow() {
        toIfOn("deepBelow");
    }

    void toIfOn(String text) {
        ifOn(text);
    }

    void deepAbove() {
        ifOnPrint("deepAbove");
    }

    void ifOnPrint(String text) {
        if (on) {
            print(text);
        }
    }

    void early() {
        unlessOn("early");
    }

    void unlessOn(String text) {
        if (on) return;
        System.out.println(text);
    }

    void thrown() {
        orThrow("thrown");
    }

    void orThrow(String text) {
        if (on) throw new IllegalStateException();
        print(text);
    }

    void caught() {
        trying("caught");
    }

    void trying(String text) {
        try {
            orThrow(text);
        } catch (IllegalStateException e) {
            on = false;
        }
    }

    void branches() {
        either("branches");
    }

    void either(String text) {
        if (on) {
            print(text);
        } else {
            printAgain(text);
        }
    }

    void printAgain(String text) {
        System.out.println(text);
    }

    void inLambda() {
        later("inLambda");
    }

    void later(String text) {
        List.of(1).forEach(i -> System.out.println(text));
    }

    void allBeans() {
        all.one("allBeans");
    }

    void someBeans() {
        some.one("someBeans");
    }

    void unknownField() {
        other.all("unknownField");
    }

    void unknownObject(Port port) {
        port.all("unknownObject");
    }

    void created() {
        Port port = new Printer();
        port.all("created");
    }

    void ownClass(Twice twice) {
        twice.one("ownClass");
    }

    void own() {
        if (on) System.out.println("own");
    }

    void again() {
        repeated("again", 2);
    }

    void repeated(String text, int left) {
        if (left > 0) {
            repeated(text, left - 1);
        } else {
            System.out.println(text);
        }
    }
}
