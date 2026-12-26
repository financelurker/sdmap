// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;

@Aspect
public class Limits {
  @Pointcut("if()")
  public static boolean open() {
    return shop.Store.open();
  }

  @Around("shop.aspect.Audit.layers() && args(text)")
  public Object limited(ProceedingJoinPoint point, String text) throws Throwable {
    return point.proceed(new Object[] {text + "!"});
  }

  @AfterReturning("shop.aspect.Audit.layers()")
  public void counted(JoinPoint point) {}

  @Before("execution(void shop.Orders.tested()) && open()")
  public void tested() {}

  @Before("call(void shop.Places.target(..))")
  public void call(JoinPoint point) {}

  @Around("call(int shop.Places.wrapped(int))")
  public Object wrapped(ProceedingJoinPoint point) throws Throwable {
    return shop.Store.open() ? point.proceed() : 0;
  }

  @Before("get(int shop.Places.field)")
  public void read() {}

  @Before("set(int shop.Places.field)")
  public void written() {}

  @Before("handler(IllegalArgumentException)")
  public void handled() {}

  @Before("execution(void shop.Places.both())")
  public void both() {}
}
