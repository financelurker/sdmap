// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

/** A name that a base class keeps, set on objects of different types. */
class Typed {
    interface Box {
        String getName();

        void setName(String name);
    }

    interface Host extends Box {}

    interface Page extends Box {}

    abstract static class BoxBase implements Box {
        private String name;

        public String getName() {
            return name;
        }

        public void setName(String name) {
            this.name = name;
        }

        String other(BoxBase box) {
            return box.name;
        }
    }

    static class HostBox extends BoxBase implements Host {
        HostBox() {
            setName("localhost");
        }
    }

    static class PageBox extends BoxBase implements Page {}

    void set(Host host, Page page, Box box) {
        host.setName("host");
        page.setName("page");
        box.setName("any");
    }

    void setTested(Box box) {
        if (box instanceof Page) {
            box.setName("tested");
        }
    }

    void print(String s) {
        System.out.println(s);
    }

    void declared(Host host) {
        print(host.getName());
    }

    void general(Box box) {
        print(box.getName());
    }

    void tested(Box box) {
        Box found = null;
        if (box instanceof Page) {
            found = box;
        }
        if (found != null) {
            print(found.getName());
        }
    }

    void testedNot(Box box) {
        if (!(box instanceof Host)) {
            return;
        }
        print(box.getName());
    }

    void ofOther(HostBox host, BoxBase box) {
        print(host.other(box));
    }
}
