// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package shop.aspect;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;

@Aspect("perthis(execution(* shop.Session.*(..)))")
public class PerSession {
  @Before("execution(* shop.Session.use())")
  public void used() {}
}
