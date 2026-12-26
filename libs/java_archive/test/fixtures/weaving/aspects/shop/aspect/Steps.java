// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.After;
import org.aspectj.lang.annotation.AfterThrowing;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;

/** Advice at places within methods: several at one, and places without a step of their own. */
@Aspect
public class Steps {
  @Around("call(void shop.Places.ended())")
  public Object round(ProceedingJoinPoint point) throws Throwable {
    return point.proceed();
  }

  @After("call(void shop.Places.ended())")
  public void behind() {}

  @AfterThrowing("call(void shop.Places.ended())")
  public void failed() {}

  @Before("call(StringBuilder.new(String))")
  public void created() {}

  @Before("set(static int shop.Places.count)")
  public void counted() {}

  @After(
      "execution(void shop.Places.nested()) || withincode(void shop.Places.nested())"
          + " && (call(void ended()) || set(* count))")
  public void everywhere() {}

  @Before("handler(IllegalStateException)")
  public void caught() {}
}
