package io.github.rjdestigter.financy.engine

/**
 * The engine's C functions (docs/android.md), through the JNI shim in src/main/c/financy_jni.c. Text goes both ways as
 * UTF-8 bytes. Null means the engine gave nothing back.
 */
internal object NativeBridge {
    init {
        System.loadLibrary("c++_shared")
        System.loadLibrary("FinanceMobile")
        System.loadLibrary("financy_jni")
    }

    external fun version(): ByteArray?
    external fun open(file: ByteArray, today: ByteArray): ByteArray?
    external fun demo(today: ByteArray): ByteArray?
    external fun call(session: Long, request: ByteArray): ByteArray?
    external fun bytesToSave(session: Long): ByteArray?
    external fun close(session: Long)
}
