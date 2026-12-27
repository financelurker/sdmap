// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.management.ManagementFactory;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ServiceLoader;
import javax.management.ObjectName;

/** Runs code by its name, or by an object that the JDK makes for it. */
class Named {
  @Retention(RetentionPolicy.RUNTIME)
  @interface On {}

  interface Port {
    void go();
  }

  static class PortA implements Port {
    public void go() {}
  }

  static class PortB implements Port {
    @On
    public void go() {}

    public void other() {}
  }

  static class Handler implements InvocationHandler {
    public Object invoke(Object proxy, Method method, Object[] args) {
      return null;
    }
  }

  public interface CacheMBean {
    int getSize();

    void clear();
  }

  static class Cache implements CacheMBean {
    private int size;

    public int getSize() {
      return size;
    }

    public void clear() {}

    public void other() {}
  }

  private final Port proxy = proxy();

  static Port proxy() {
    return (Port)
        Proxy.newProxyInstance(
            Port.class.getClassLoader(), new Class<?>[] {Port.class}, new Handler());
  }

  void method() throws Exception {
    PortA.class.getMethod("go").invoke(new PortA());
  }

  void handle() throws Throwable {
    MethodHandles.lookup()
        .findVirtual(PortA.class, "go", MethodType.methodType(void.class))
        .invoke(new PortA());
  }

  void created() throws Exception {
    Port port =
        (Port) Class.forName("io.sdmap.handed.Named$PortA").getDeclaredConstructor().newInstance();
    port.go();
  }

  private Port make(Class<? extends Port> type) throws Exception {
    return type.getDeclaredConstructor().newInstance();
  }

  void passed() throws Exception {
    make(PortA.class).go();
  }

  void annotated() throws Exception {
    Port port = new PortB();
    for (Method method : port.getClass().getMethods()) {
      if (method.isAnnotationPresent(On.class)) {
        method.invoke(port);
      }
    }
  }

  void service() {
    for (Port port : ServiceLoader.load(Port.class)) {
      port.go();
    }
  }

  void proxied() {
    proxy.go();
  }

  void forwarded() {
    Port target = new PortB();
    Port port =
        (Port)
            Proxy.newProxyInstance(
                Port.class.getClassLoader(),
                new Class<?>[] {Port.class},
                (proxy, method, args) -> method.invoke(target, args));
    port.go();
  }

  void managed() throws Exception {
    ManagementFactory.getPlatformMBeanServer()
        .registerMBean(new Cache(), new ObjectName("a:type=Cache"));
  }

  /** The name is known only when it runs. */
  void unknown(String name) throws Exception {
    PortA.class.getMethod(name).invoke(new PortA());
  }
}
