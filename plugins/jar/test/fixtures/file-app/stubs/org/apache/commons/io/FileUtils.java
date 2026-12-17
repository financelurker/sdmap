// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.apache.commons.io;

import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.Charset;
import java.util.Collection;
import java.util.Iterator;
import java.util.List;

/** Placeholder with the real name and method signatures of Apache Commons IO. */
public class FileUtils {
    public static File getFile(String... names) { return null; }
    public static File getFile(File directory, String... names) { return null; }
    public static String readFileToString(File file, Charset charset) { return null; }
    public static byte[] readFileToByteArray(File file) { return null; }
    public static List<String> readLines(File file, Charset charset) { return null; }
    public static Iterator<String> lineIterator(File file) { return null; }
    public static InputStream openInputStream(File file) { return null; }
    public static void writeStringToFile(File file, String data, Charset charset) {}
    public static void writeByteArrayToFile(File file, byte[] data) {}
    public static void writeLines(File file, Collection<?> lines) {}
    public static void write(File file, CharSequence data, Charset charset) {}
    public static OutputStream openOutputStream(File file) { return null; }
    public static void touch(File file) {}
    public static void forceDelete(File file) {}
    public static boolean deleteQuietly(File file) { return true; }
    public static void copyFile(File src, File dest) {}
    public static void copyFileToDirectory(File src, File destDir) {}
    public static void copyDirectory(File srcDir, File destDir) {}
    public static void moveFile(File src, File dest) {}
    public static void moveFileToDirectory(File src, File destDir, boolean createDestDir) {}
    public static Collection<File> listFiles(File directory, String[] extensions, boolean recursive) { return null; }
    public static Iterator<File> iterateFiles(File directory, String[] extensions, boolean recursive) { return null; }
}
