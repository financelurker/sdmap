// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.ledger;

import java.sql.Statement;

/** Hands a statement on to methods of its own, which may not use it. */
public class HandedStatements {
  private Statement statement;
  private boolean on;

  public void sure() throws Exception {
    surely("delete from handed_sure");
  }

  public void possible() throws Exception {
    perhaps("delete from handed_possible");
  }

  public void both() throws Exception {
    either("delete from handed_both");
  }

  public void caught() {
    tried("delete from handed_caught");
  }

  private void surely(String sql) throws Exception {
    statement.executeUpdate(sql);
  }

  private void perhaps(String sql) throws Exception {
    if (on) {
      statement.executeUpdate(sql);
    }
  }

  private void either(String sql) throws Exception {
    if (on) {
      statement.executeUpdate(sql);
    } else {
      statement.execute(sql);
    }
  }

  private void tried(String sql) {
    try {
      check();
      statement.executeUpdate(sql);
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
