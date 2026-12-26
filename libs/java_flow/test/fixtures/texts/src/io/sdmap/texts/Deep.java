// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

/** Texts that come a long way, or around a circle of calls, to `print`. */
class Deep {
    interface Name {
        String text();
    }

    static class A implements Name {
        public String text() {
            return "a";
        }
    }

    static class B implements Name {
        public String text() {
            return "b";
        }
    }

    static class C implements Name {
        public String text() {
            return "c";
        }
    }

    static class D implements Name {
        public String text() {
            return "d";
        }
    }

    static class E implements Name {
        public String text() {
            return "e";
        }
    }

    void print(String text) {
        System.out.println(text);
    }

    void deep() {
        p1("deep");
    }

    void p1(String s) {
        p2(s);
    }

    void p2(String s) {
        p3(s);
    }

    void p3(String s) {
        p4(s);
    }

    void p4(String s) {
        p5(s);
    }

    void p5(String s) {
        p6(s);
    }

    void p6(String s) {
        p7(s);
    }

    void p7(String s) {
        print(s);
    }

    void path(String folder, String file) {
        print(folder + "/" + file);
    }

    void first() {
        path("a", "1");
    }

    void second() {
        path("b", "2");
    }

    void again(String s, int left) {
        if (left > 0) {
            again(s + "x", left - 1);
        } else {
            print("again " + s);
        }
    }

    void startAgain() {
        again("start", 3);
    }

    void ping(String s, int left) {
        if (left > 0) {
            pong("i" + s, left - 1);
        } else {
            print("ping " + s);
        }
    }

    void pong(String s, int left) {
        ping("o" + s, left);
    }

    void startPing() {
        ping("start", 3);
    }

    String grown(int left) {
        return left == 0 ? "end" : "y" + grown(left - 1);
    }

    void result() {
        print(grown(3));
    }

    void anyOf(Name name) {
        print("any " + name.text());
    }
}
