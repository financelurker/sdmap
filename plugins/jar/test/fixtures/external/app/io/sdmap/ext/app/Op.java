// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.app;

/** Constants with and without a class body of their own. */
public enum Op {
  ADD {
    @Override
    int apply(int a, int b) {
      return a + b;
    }
  },
  KEEP,
  SUB {
    @Override
    int apply(int a, int b) {
      return a - b;
    }
  };

  int apply(int a, int b) {
    return a;
  }
}
