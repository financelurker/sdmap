// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;

/** Only for the class that aop.xml gives as its scope. */
@Aspect
public class Everywhere {
  @Before("execution(* *(..))")
  public void entered() {}
}
