// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.Optional;

/** What code asks of the objects it works on, and what it does with them. */
public class Asks {
  enum State {
    OPEN,
    PAID,
    SENT
  }

  static State current = State.OPEN;

  State state;
  Asks next;
  int count;

  Optional<Asks> find(String id) {
    return Optional.empty();
  }

  void pay(String id) {
    Asks found = find(id).orElseThrow();
    if (found.state != State.OPEN) {
      throw new IllegalStateException();
    }
    found.state = State.PAID;
  }

  void turned(String id) {
    Asks found = find(id).orElseThrow(() -> new NotFound(id));
    if (State.PAID == found.state) {
      found.next.state = State.SENT;
    }
  }

  void chosen(Asks one, Asks other, boolean first) {
    Asks found = first ? one : other;
    if (found == null || found.count == 3) {
      return;
    }
    found.count = 0;
  }

  /** The tests ask for what the field held before, not for what it holds then. */
  void earlier(Asks one, boolean first) {
    State old = one.state;
    State chosen = first ? state : State.OPEN;
    one.state = State.PAID;
    state = State.SENT;
    if (old == State.OPEN) {
      one.count = 1;
    }
    if (chosen == State.OPEN) {
      one.count = 2;
    }
  }

  /** A static field that changes is no constant. */
  void changing(boolean first) {
    State old = current;
    if (state == current) {
      current = State.PAID;
    }
    if (old == null) {
      count = 1;
    }
    if ((first ? old : state) == null) {
      count = 2;
    }
  }

  /** Nothing here says which value it is. */
  boolean unclear(Asks one, State wanted) {
    if (one.state == wanted) {
      return true;
    }
    if (State.OPEN == State.PAID) {
      return true;
    }
    return one.state.compareTo(State.SENT) > 0;
  }

  /** The call that always throws gets a node of its own, before the last test. */
  void failing(Asks one) {
    try {
      fail();
    } catch (IllegalStateException e) {
      one = find("1").orElseThrow();
      if (one.state == State.OPEN) {
        one.state = State.PAID;
      }
    }
  }

  static void fail() {
    throw new IllegalStateException();
  }
}
