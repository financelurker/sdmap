// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

/** A method with more steps than the control flow keeps. */
public class Huge {
  /** 10 `finally` in each other: javac copies each one twice. */
  public void run() {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    try { log("a"); } finally {
    log("0"); log("1"); log("2"); log("3"); log("4");
    }}}}}}}}}}
  }

  private void log(String text) {}
}
