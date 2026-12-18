// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of an annotation. Only the name ends up in the bytecode of
// the callbacks app; this file is never packaged.
package jakarta.persistence;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

@Retention(RetentionPolicy.RUNTIME)
public @interface OneToMany {
  String mappedBy() default "";

  CascadeType[] cascade() default {};

  boolean orphanRemoval() default false;
}
