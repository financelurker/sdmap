// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

/** Reads fields that a class below hides with one of the same name. */
class Hidden {
  static class Base {
    Named.Port job = new Named.PortA();
    Named.Port other;
  }

  static class Below extends Base {
    Named.Port job = new Named.PortB();

    void own() {
      job.go();
    }

    void above() {
      super.job.go();
    }

    void inherited() {
      other.go();
    }
  }

  void declared() {
    Base base = new Below();
    base.job.go();
  }

  void exact() {
    new Below().job.go();
  }
}
