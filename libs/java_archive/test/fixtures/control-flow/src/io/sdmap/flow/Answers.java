// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.Objects;

/** The ways to ask whether a value is a constant, and to find the constant for a value. */
public class Answers {
  enum State {
    OPEN(1, "o"),
    PAID(2, "p"),
    GONE(3, "g");

    static final Integer CODE = 2;

    final int code;
    final String text;

    State(int code, String text) {
      this.code = code;
      this.text = text;
    }

    int getCode() {
      return code;
    }

    boolean over() {
      return this == PAID || this == GONE;
    }

    boolean overBySwitch() {
      return switch (this) {
        case PAID, GONE -> true;
        default -> false;
      };
    }

    static State byCode(int code) {
      for (State state : values()) {
        if (state.code == code) {
          return state;
        }
      }
      throw new IllegalArgumentException();
    }

    static State byGetter(Integer code) {
      for (State state : values()) {
        if (state.getCode() == code) {
          return state;
        }
      }
      return null;
    }

    static State byText(String text) {
      for (State state : values()) {
        if (state.text.equals(text)) {
          return state;
        }
      }
      return null;
    }

    /** The constant after the one that is found is another one. */
    static State after(int code) {
      State before = OPEN;
      for (State state : values()) {
        if (before.code == code) {
          return state;
        }
        before = state;
      }
      return null;
    }

    static State bySwitch(int code) {
      return switch (code) {
        case 1 -> OPEN;
        case 2 -> PAID;
        default -> GONE;
      };
    }

    static State byChoice(int code) {
      return code == 1 ? OPEN : code == 2 ? PAID : null;
    }
  }

  /** Its own `equals` says what is the same. */
  static class Tag {
    static final Tag ONE = new Tag();

    @Override
    public boolean equals(Object other) {
      return true;
    }

    @Override
    public int hashCode() {
      return 0;
    }
  }

  State state;
  Integer code;
  String text;
  Tag tag;
  boolean marked;

  boolean isOpen() {
    return state == State.OPEN;
  }

  boolean closed() {
    return !isOpen();
  }

  boolean equal() {
    return State.OPEN.equals(state) || Objects.equals(state, State.PAID);
  }

  boolean neither() {
    return !(state == State.OPEN || state == State.PAID);
  }

  boolean both() {
    return state == State.OPEN && marked;
  }

  boolean paidByCode() {
    return code != null && code == State.PAID.getCode();
  }

  boolean paidByField() {
    return code.equals(State.PAID.code);
  }

  boolean changed() {
    if (state == State.OPEN) {
      return true;
    }
    number();
    return state == State.PAID;
  }

  boolean paidByName() {
    return State.PAID.name().equals(text);
  }

  boolean paidByText() {
    return "PAID".equals(text);
  }

  boolean tagged() {
    return Tag.ONE.equals(tag);
  }

  boolean mixed() {
    return state.equals(text);
  }

  State named() {
    return State.valueOf(text);
  }

  int number() {
    switch (text) {
      case "A":
        return 1;
      case "B":
        return 2;
      default:
        return 0;
    }
  }

  /** What holds before a loop may not hold in it. */
  boolean looped(int times) {
    for (int i = 0; i < times; i++) {
      state = State.PAID;
      if (state == State.GONE) {
        return true;
      }
    }
    return false;
  }

  static boolean never(State state) {
    return state == State.OPEN && state == State.PAID;
  }

  static boolean partly(State state, String flag) {
    return state == State.OPEN && flag.isEmpty();
  }

  static boolean many(State state, int a, int b, int c, int d, int e) {
    return state == State.OPEN
        && (a == 1 || b == 1)
        && (c == 1 || d == 1)
        && (e == 1 || a == 2)
        && (b == 2 || c == 2);
  }

  /** A value may be what two constants hold, if they hold the same. */
  static boolean bothCodes(int code) {
    return code == State.OPEN.code && code == State.PAID.code;
  }

  static boolean numberAndCode(int code) {
    return code == 2 && code == State.PAID.code;
  }

  static boolean twoNumbers(int code) {
    return code == 1 && code == 2;
  }

  static boolean twoSpellings(State state) {
    return state == State.OPEN && State.OPEN.equals(state);
  }

  /** Two texts or numbers may be equal without being one object. */
  boolean sameText() {
    return text == "PAID";
  }

  boolean otherText() {
    return text != "PAID";
  }

  static boolean sameNumber(Integer code) {
    return code == State.CODE;
  }

  static boolean otherState(State state) {
    return state != State.OPEN;
  }

  static boolean noNumber(Integer code) {
    return null == code;
  }

  static boolean isState(Object value) {
    return value instanceof State;
  }

  void onState(Object value) {
    if (value instanceof State) {
      number();
    }
  }

  void onlyText() {
    if (text == "PAID") {
      number();
    }
  }

  void notText() {
    if (text != "PAID") {
      number();
    }
  }

  /** What is not the same for good, or not known: `rank`, `name` and what `OWN` answers. */
  enum Kind {
    PLAIN(1),
    OWN(2) {
      @Override
      int getCode() {
        return 9;
      }
    };

    final Integer code;
    final long name;
    int rank;

    Kind(Integer code) {
      this(code, 7);
    }

    Kind(int code, int rank) {
      this.code = code;
      this.name = System.nanoTime();
      this.rank = rank;
    }

    int getCode() {
      return code;
    }
  }
}
