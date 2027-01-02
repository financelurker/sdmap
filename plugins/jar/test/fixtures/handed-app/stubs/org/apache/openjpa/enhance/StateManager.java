// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.openjpa.enhance;

public interface StateManager {
  boolean isDirty();

  void settingStringField(PersistenceCapable object, int field, String value);
}
