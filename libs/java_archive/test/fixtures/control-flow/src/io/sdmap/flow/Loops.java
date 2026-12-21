// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.Enumeration;
import java.util.Iterator;
import java.util.List;
import java.util.ListIterator;
import java.util.Map;
import java.util.Vector;

/** Loops over the elements of collections, iterators and arrays. */
public class Loops {
  private List<Owner> owners;

  /** for-each over a list in a parameter. */
  public void each(List<Owner> list) {
    for (Owner owner : list) {
      owner.visits();
    }
  }

  /** for-each over a field, nested in a for-each over a map's entries. */
  public int nested(Map<String, Owner> byName) {
    int total = 0;
    for (Map.Entry<String, Owner> entry : byName.entrySet()) {
      for (Owner other : owners) {
        total += other.visits() + entry.getValue().visits();
      }
    }
    return total;
  }

  /** An iterator by hand, with remove and a way out of the loop. */
  public void prune(List<Owner> list) {
    Iterator<Owner> it = list.iterator();
    while (it.hasNext()) {
      Owner owner = it.next();
      if (owner.isNew()) {
        it.remove();
      } else if (owner.visits() > 9) {
        return;
      }
    }
  }

  /** An enumeration and a list iterator whose elements are not stored. */
  public void legacy(Vector<Owner> vector, List<Owner> list) {
    Enumeration<Owner> e = vector.elements();
    while (e.hasMoreElements()) {
      e.nextElement().visits();
    }
    ListIterator<Owner> li = list.listIterator();
    while (li.hasNext()) {
      li.set(li.next());
    }
  }

  /** for-each over an array, and a counted loop that is no loop over elements. */
  public int arrays(Owner[] all, int[] counts) {
    int total = 0;
    for (Owner owner : all) {
      total += owner.visits();
    }
    for (int i = 0; i < counts.length; i++) {
      total += counts[i];
    }
    return total;
  }

  /** A branch that only changes a variable. */
  public int clamp(int value, int max) {
    int result = value;
    if (value > max) {
      result = max;
    }
    return result;
  }
}
