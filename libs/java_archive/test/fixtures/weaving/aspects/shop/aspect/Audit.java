// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.After;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.AfterThrowing;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.DeclarePrecedence;
import org.aspectj.lang.annotation.Pointcut;

@Aspect
@DeclarePrecedence("shop.aspect.Audit, shop.aspect.Limits, *")
public class Audit {
  @Pointcut("execution(* shop.Orders.layers(String))")
  public void layers() {}

  @Before("execution(void shop.Orders.before())")
  public void before(JoinPoint point) {}

  @Before("execution(shop.Orders.new(..))")
  public void created() {}

  @AfterReturning(pointcut = "execution(int shop.Orders.after(..))", returning = "sum")
  public void returned(int sum) {}

  @AfterThrowing(pointcut = "execution(int shop.Orders.after(..))", throwing = "e")
  public void failed(IllegalStateException e) {}

  @After("execution(int shop.Orders.after(..)) && args(lines, limit)")
  public void done(JoinPoint point, java.util.List<String> lines, int limit) {}

  @Around("execution(* shop.Orders.around(..))")
  public Object timed(ProceedingJoinPoint point) throws Throwable {
    long start = System.nanoTime();
    Object result = point.proceed();
    System.out.println(System.nanoTime() - start);
    return result;
  }

  /** Takes the same as timed(). */
  @Around("execution(static * shop.Orders.shared())")
  public Object cached(ProceedingJoinPoint point) throws Throwable {
    if (shop.Store.open()) {
      return null;
    }
    return point.proceed();
  }

  @Before("layers()")
  public void logged() {}

  @Around("execution(void shop.Orders.inClosure())")
  public Object later(ProceedingJoinPoint point) throws Throwable {
    java.util.concurrent.Callable<Object> call =
        () -> {
          try {
            return point.proceed();
          } catch (Throwable e) {
            throw new IllegalStateException(e);
          }
        };
    return call.call();
  }

  @Before("@annotation(shop.Audited)")
  public void audited() {}

  @Before("execution(void shop.Orders.inFlow()) && cflow(execution(void shop.Orders.outer()))")
  public void inFlow() {}

  @Before("execution(private void shop.Orders.hidden())")
  public void hidden() {}
}
