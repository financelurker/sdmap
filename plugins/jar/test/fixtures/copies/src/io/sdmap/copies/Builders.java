// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.copies;

/** Builders whose setters return the builder in the ways Lombok writes them. */
public class Builders {
  /** Setters that return self(), as @SuperBuilder writes them. */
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

  /** A setter whose self() may return another object: not fluent. */
  public abstract static class OddBuilder {
    private String name;

    public OddBuilder name(String name) {
      this.name = name;
      return self();
    }

    protected abstract OddBuilder self();
  }

  /** The builder that runs returns another object. */
  public static final class OddBuilderImpl extends OddBuilder {
    @Override
    protected OddBuilder self() {
      return new OddBuilderImpl();
    }
  }

  /** Adds one element, as @Singular writes it. */
  public static class TagsBuilder {
    private java.util.ArrayList<String> tags;

    public TagsBuilder tag(String tag) {
      if (this.tags == null) this.tags = new java.util.ArrayList<String>();
      this.tags.add(tag);
      return this;
    }
  }

  /** Stores one parameter as it is, and one changed. */
  public static final class Pair {
    private final String left;
    private final String right;

    public Pair(String left, String right) {
      this.left = left;
      this.right = right.trim();
    }
  }
}
