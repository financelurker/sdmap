// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

/** Objects filled from values: where each value a setter gets comes from. */
public class Fills {
  /** A value object with a builder whose setters return the builder. */
  public static class Summary {
    private final String id;
    private final long total;
    private final String status;

    Summary(String id, long total, String status) {
      this.id = id;
      this.total = total;
      this.status = status;
    }

    public static Builder builder() {
      return new Builder();
    }

    /** Fluent setters, as Lombok writes them. */
    public static class Builder {
      private String id;
      private long total;
      private String status;

      public Builder id(String id) {
        this.id = id;
        return this;
      }

      public Builder total(long total) {
        this.total = total;
        return this;
      }

      public Builder status(String status) {
        this.status = status;
        return this;
      }

      public Summary build() {
        return new Summary(id, total, status);
      }
    }
  }

  /** A record: its constructor stores each parameter in a field. */
  public record Point(int x, int y) {}

  /** A copy with one value changed, as Lombok's @With writes it. */
  public static final class Tagged {
    private final String name;
    private final java.util.ArrayList<String> tags;

    public Tagged(String name, java.util.ArrayList<String> tags) {
      this.name = name;
      this.tags = tags;
    }

    public Tagged withName(String name) {
      return this.name == name ? this : new Tagged(name, this.tags);
    }

    /** Adds one element, as Lombok's @Singular writes it. */
    public static class Builder {
      private java.util.ArrayList<String> tags;

      public Builder tag(String tag) {
        if (this.tags == null) this.tags = new java.util.ArrayList<String>();
        this.tags.add(tag);
        return this;
      }
    }
  }

  /** Setters that return self(), as Lombok's @SuperBuilder writes them. */
  public abstract static class PartBuilder<B extends PartBuilder<B>> {
    private String id;

    public B id(String id) {
      this.id = id;
      return self();
    }

    protected abstract B self();
  }

  /** The builder that runs: self() returns this. */
  public static final class PartBuilderImpl extends PartBuilder<PartBuilderImpl> {
    @Override
    protected PartBuilderImpl self() {
      return this;
    }
  }

  Point point(Owner owner) {
    return new Point(owner.visits(), 2);
  }

  Summary chain(Owner owner) {
    return Summary.builder()
        .id(owner.getName())
        .total(total(owner))
        .status(owner.isNew() ? "new" : "old")
        .build();
  }

  Summary[] split(Owner owner) {
    Summary.Builder a = Summary.builder();
    Summary.Builder c = Summary.builder();
    a.id(owner.getName() + "-a");
    c.id(owner.getName() + "-c");
    a.total(total(owner) / 2);
    c.total(total(owner) - total(owner) / 2);
    return new Summary[] {a.build(), c.build()};
  }

  Summary guarded(Owner owner, String name) {
    Summary.Builder b = Summary.builder().id(name);
    if (owner.isNew()) {
      b.status("new");
    }
    return b.total(7).build();
  }

  Owner copy(Owner from) {
    Owner to = new Owner();
    to.setName(from.getName());
    return to;
  }

  private long total(Owner owner) {
    return owner.visits() * 10L;
  }
}
