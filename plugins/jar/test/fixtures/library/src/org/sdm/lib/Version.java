// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.sdm.lib;

/** Comparable to itself: the compiler adds a bridge method. */
public class Version implements Comparable<Version> {
  @Override
  public int compareTo(Version other) {
    return 0;
  }
}
