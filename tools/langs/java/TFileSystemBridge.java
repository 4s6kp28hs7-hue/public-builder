package org.teavm.classlib.java.io;

import java.io.IOException;
import org.teavm.jso.JSObject;
import org.teavm.runtime.fs.VirtualFile;
import org.teavm.runtime.fs.VirtualFileAccessor;

/** In place of the one of the package: files live in memory while the program runs (java.part.js brings them and puts them back). */
public final class TFileSystemBridge {
    private TFileSystemBridge() { }
    public static void install(JSObject program) { }
    static void beforeRead(TFile file) throws IOException {
        VirtualFile f = file.findVirtualFile();
        if (f == null || !f.isFile()) throw new IOException(file.getPath() + (f != null && f.isDirectory() ? " (Is a directory)" : " (No such file or directory)"));
    }
    static void beforeWrite(TFile file, boolean append) throws IOException {
        VirtualFile f = file.findVirtualFile();
        if (f != null && f.isFile()) return;
        VirtualFile parent = parentOrRoot(file);
        if (f != null && f.isDirectory()) throw new IOException(file.getPath() + " (Is a directory)");
        if (parent == null || !parent.isDirectory()) throw new IOException(file.getPath() + " (No such file or directory)");
        parent.createFile(file.getName());
    }
    static void afterWrite(TFile file, VirtualFileAccessor accessor) throws IOException { }
    static void close(TFile file, String mode, VirtualFileAccessor accessor) throws IOException { }
    static VirtualFile parentOrRoot(TFile file) {
        VirtualFile parent = file.findParentFile();
        return parent != null ? parent : new TFile("/").findVirtualFile();
    }
    public static void completeOpenExternal(int request, int result) { }
}
