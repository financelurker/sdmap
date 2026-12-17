// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package com.google.common.io;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.File;
import java.io.OutputStream;
import java.nio.charset.Charset;
import java.util.List;

/** Placeholder with the real name and method signatures of Guava's Files. */
public final class Files {
    public static List<String> readLines(File file, Charset charset) { return null; }
    public static Object asCharSource(File file, Charset charset) { return null; }
    public static Object asByteSource(File file) { return null; }
    public static byte[] toByteArray(File file) { return null; }
    public static BufferedReader newReader(File file, Charset charset) { return null; }
    public static void write(byte[] from, File to) {}
    public static Object asCharSink(File file, Charset charset, Object... modes) { return null; }
    public static Object asByteSink(File file, Object... modes) { return null; }
    public static BufferedWriter newWriter(File file, Charset charset) { return null; }
    public static void touch(File file) {}
    public static void copy(File from, File to) {}
    public static void copy(File from, OutputStream to) {}
    public static void move(File from, File to) {}
}
