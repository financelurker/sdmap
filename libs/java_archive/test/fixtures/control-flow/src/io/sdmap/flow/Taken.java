// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.Set;

/** Objects taken out of collections and optionals that the method makes. */
class Taken {
  void loop() {
    for (Object o : List.of(new Owner(), new NotFound("x"))) o.hashCode();
  }

  Object first() {
    return Set.of(new Owner()).iterator().next();
  }

  Object cast() {
    return Optional.of(new Owner()).map(x -> (Object) x).get();
  }

  Object orThrow() {
    return Optional.ofNullable(new Owner()).orElseThrow();
  }

  Object changeable() {
    List<Object> list = new ArrayList<>(List.of(new Owner()));
    return list.get(0);
  }

  Object unknown(Object[] all) {
    return List.of(new Owner(), all[0]).get(0);
  }

  Object array(Object[] all) {
    return List.of(all).get(0);
  }

  Object element(Object[] all, int i) {
    return Optional.of(all[i]).get();
  }

  Object changed() {
    return Optional.of(new Owner()).map(x -> x.getName()).get();
  }

  Object constant() {
    return List.of("a", "b").get(1);
  }
}
