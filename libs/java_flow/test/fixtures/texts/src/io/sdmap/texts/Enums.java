// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.texts;

import static io.sdmap.texts.Texts.send;

/** Passes the texts of the constants of enums. */
class Enums {
    private static final Text CHOSEN = Text.FIRST;
    private Text changing = Text.FIRST;

    interface Named {
        String text();
    }

    enum Text implements Named {
        FIRST("first"),
        SECOND("second");

        final String value;

        Text(String value) {
            this.value = value;
        }

        public String text() {
            return value;
        }

        String after(String before) {
            return before + value;
        }
    }

    enum Body {
        FIRST {
            String text() {
                return "body of FIRST";
            }
        },
        SECOND {
            String text() {
                return "body of SECOND";
            }
        };

        abstract String text();
    }

    enum Delegating {
        FIRST("to ", "first"),
        SECOND("second");

        final String value;

        Delegating(String text) {
            this("to ", text);
        }

        Delegating(String before, String text) {
            value = before + text;
        }
    }

    enum Late {
        FIRST(System.lineSeparator()),
        SECOND("late");

        final String value;

        Late(String value) {
            this.value = value;
        }
    }

    void enumField() {
        send(Text.FIRST.value);
    }

    void enumMethod() {
        send(Text.FIRST.text());
    }

    void enumBuilt() {
        send(Text.FIRST.after("a "));
    }

    void enumLocal() {
        Text text = Text.SECOND;
        send(text.value);
    }

    void enumChosen() {
        send(CHOSEN.value);
    }

    void enumOwnBody() {
        send(Body.FIRST.text());
    }

    void enumDelegated() {
        send(Delegating.SECOND.value);
    }

    void enumBehindInterface() {
        Named named = Text.FIRST;
        send(named.text());
    }

    void enumComputed() {
        send(Late.FIRST.value);
    }

    void enumEither(boolean first) {
        send((first ? Text.FIRST : Text.SECOND).value);
    }

    void enumOpen(Text text) {
        send(text.value);
    }

    void enumChanging() {
        send(changing.value);
    }

    void change(Text text) {
        changing = text;
    }

    void enumAll() {
        for (Text text : Text.values()) {
            send(text.value);
        }
    }

    void enumPassFirst() {
        passed(Text.FIRST);
    }

    void enumPassSecond() {
        passed(Text.SECOND);
    }

    private void passed(Named text) {
        send("passed " + text.text());
    }
}
