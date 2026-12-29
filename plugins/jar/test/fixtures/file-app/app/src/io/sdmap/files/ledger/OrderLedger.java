// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.ledger;

import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.List;
import java.util.function.Consumer;
import javax.sql.DataSource;

/** Keeps the imported orders in a database, through plain JDBC. */
public class OrderLedger {
  private final DataSource dataSource;
  private final String archive;

  public OrderLedger(DataSource dataSource, String archive) {
    this.dataSource = dataSource;
    this.archive = archive;
  }

  public void add(long id) throws SQLException {
    try (Connection c = dataSource.getConnection();
        PreparedStatement p = c.prepareStatement("insert into ledger (id) values (?)")) {
      p.setLong(1, id);
      p.executeUpdate();
    }
  }

  public int count() throws SQLException {
    try (Connection c = dataSource.getConnection();
        Statement s = c.createStatement();
        ResultSet r = s.executeQuery("select count(*) from ledger")) {
      return r.next() ? r.getInt(1) : 0;
    }
  }

  public void removeAll(Connection c, List<Long> ids) throws SQLException {
    try (PreparedStatement p = c.prepareStatement("delete from archive.ledger where id = ?")) {
      for (Long id : ids) {
        p.setLong(1, id);
        p.addBatch();
      }
      p.executeBatch();
    }
  }

  public void clear(Connection c) throws SQLException {
    try (Statement s = c.createStatement()) {
      s.addBatch("delete from ledger_line");
      s.addBatch("delete from ledger");
      s.executeBatch();
    }
  }

  /** Runs one of two statements. */
  public void close(Connection c, boolean paid) throws SQLException {
    PreparedStatement p;
    if (paid) {
      p = c.prepareStatement("update ledger set closed = 1");
    } else {
      p = c.prepareStatement("insert into reminder (days) values (14)");
    }
    p.execute();
  }

  /** Its callers decide the SQL. */
  private int update(Connection c, String sql) throws SQLException {
    try (PreparedStatement p = c.prepareStatement(sql)) {
      return p.executeUpdate();
    }
  }

  public void book(Connection c) throws SQLException {
    update(c, "update booking set done = 1");
  }

  /** Names no table. */
  public void setUp(Connection c) throws SQLException {
    try (Statement s = c.createStatement()) {
      s.execute("set schema shop");
    }
  }

  /** Prepares a statement that {@link #forget} executes. */
  public PreparedStatement forgotten(Connection c) throws SQLException {
    return c.prepareStatement("delete from forgotten");
  }

  /** The statement comes from another method. */
  public void forget(Connection c) throws SQLException {
    try (PreparedStatement p = forgotten(c)) {
      p.execute();
    }
  }

  /** Gives its statement to code that the map does not have. */
  public void handOver(Connection c, Consumer<PreparedStatement> next) throws SQLException {
    next.accept(c.prepareStatement("delete from outbox"));
  }

  /** Never executes its statement. */
  public void prepareOnly(Connection c) throws SQLException {
    try (PreparedStatement p = c.prepareStatement("delete from unused")) {
      p.setLong(1, 1);
    }
  }

  /** Prepares a statement. */
  public interface Preparing {
    PreparedStatement prepare(String sql) throws SQLException;
  }

  /** The call that a method reference stands for has no SQL here. */
  public void prepareLater(Connection c, Consumer<Preparing> next) {
    next.accept(c::prepareStatement);
  }

  /** Nothing in the map says what the statement is. */
  public void run(PreparedStatement p) throws SQLException {
    p.executeUpdate();
  }

  /** The table is known only at run time. */
  public void move(Connection c) throws SQLException {
    try (Statement s = c.createStatement()) {
      s.executeUpdate("insert into " + archive + " select * from ledger");
    }
  }

  public void closeYear(Connection c) throws SQLException {
    try (CallableStatement s = c.prepareCall("{call close_year(?)}")) {
      s.setInt(1, 2026);
      s.execute();
    }
  }
}
