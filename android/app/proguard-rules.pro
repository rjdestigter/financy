# R8 rules for the release build. The JNI shim (src/main/c/financy_jni.c) finds NativeBridge's external functions by
# their class and method names, so neither may be renamed or removed.
-keep class io.github.rjdestigter.financy.engine.NativeBridge {
    native <methods>;
}
