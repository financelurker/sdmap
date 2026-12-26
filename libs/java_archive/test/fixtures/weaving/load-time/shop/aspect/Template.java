// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;

/** Where it applies is up to aop.xml. */
@Aspect
public abstract class Template {
  @Pointcut
  protected abstract void where();

  @Before("where()")
  public void applied() {}
}
