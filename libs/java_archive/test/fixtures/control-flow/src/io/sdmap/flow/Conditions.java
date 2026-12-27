// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.flow;

/** Conditions of every kind of value, for the texts that name them. */
class Conditions {
    int[] counts;
    double rate;

    Object next() {
        return null;
    }

    int read() {
        return 0;
    }

    void a() {}

    void less(double d) {
        if (d < 2.5) a();
    }

    void notLess(double d) {
        if (!(d < 2.5)) a();
    }

    void atMost(float f) {
        if (f <= 0.1f) a();
    }

    void notAtMost(float f) {
        if (!(f <= 0.1f)) a();
    }

    void sameRate() {
        if (rate == 1.0) a();
    }

    void element(int i) {
        if (counts[i + 1] > 3) a();
    }

    void afterwards(int i) {
        if (i++ < 3) a();
    }

    void before(int i) {
        if (counts[++i] != 0) a();
    }

    void countdown(int i) {
        while (i-- > 0) a();
    }

    void shifted(int i, long l) {
        if (i << 2 == 8) a();
        if (l >>> 3 > 1) a();
    }

    void negative(int i, int j) {
        if (-i > j) a();
        if (-(i + j) > 1) a();
        if (-(-i) > 1) a();
    }

    void converted(long l, int i) {
        if ((int) l > i) a();
        if (l > i) a();
        if ((double) i / (i + 1) > 0.5) a();
        if ((long) i << 40 > l) a();
    }

    void assigned() {
        int n;
        while ((n = read()) != -1) a();
    }

    void pattern() {
        if (next() instanceof Owner owner) owner.isNew();
    }

    void cast(Object o) {
        if (((Owner) o).isNew()) a();
    }

    void letter(char c, String s) {
        if (c >= 'a') a();
        if (s.charAt(0) == '\n') a();
        if (c + 1 == 98) a();
        if (c == '\u00e4') a();
    }

    void flags(boolean x, boolean y) {
        if (x == true) a();
        if (x != y) a();
        if (x == (y | x)) a();
    }

    void grouped(int i, int j) {
        if ((i + 1) * (j + 2) - 1 > 3) a();
    }
}
