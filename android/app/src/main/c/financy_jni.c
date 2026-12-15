// The JNI shim over the engine's bridge (docs/android.md): NativeBridge.kt's external functions, in C. Text goes both
// ways as UTF-8 byte arrays, not Java strings: JNI's string functions use modified UTF-8, which mangles emoji.
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern char *financy_version(void);
extern char *financy_open(const uint8_t *bytes, int64_t length, const char *today);
extern char *financy_demo(const char *today);
extern char *financy_call(int64_t session, const char *request);
extern uint8_t *financy_bytes_to_save(int64_t session, int64_t *length);
extern void financy_close(int64_t session);
extern void financy_free(char *text);
extern void financy_free_bytes(uint8_t *bytes);

#define BRIDGE(name) Java_io_github_rjdestigter_financy_engine_NativeBridge_##name

// A copy of a Java byte array, with a NUL after it; NULL (with an OutOfMemoryError pending) when there's no room.
static uint8_t *copy_in(JNIEnv *env, jbyteArray array, jsize *length) {
    jsize n = (*env)->GetArrayLength(env, array);
    uint8_t *copy = malloc((size_t)n + 1);
    if (copy == NULL) {
        jclass oom = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
        if (oom != NULL) (*env)->ThrowNew(env, oom, "No room for the engine's request");
        return NULL;
    }
    (*env)->GetByteArrayRegion(env, array, 0, n, (jbyte *)copy);
    copy[n] = 0;
    if (length != NULL) *length = n;
    return copy;
}

// A Java byte array of `length` bytes from `bytes`, or NULL when there's no room (with the error pending).
static jbyteArray copy_out(JNIEnv *env, const void *bytes, size_t length) {
    jbyteArray out = (*env)->NewByteArray(env, (jsize)length);
    if (out != NULL) (*env)->SetByteArrayRegion(env, out, 0, (jsize)length, (const jbyte *)bytes);
    return out;
}

// The bridge's answer as a Java byte array of its UTF-8, given back to the bridge.
static jbyteArray answer(JNIEnv *env, char *text) {
    if (text == NULL) return NULL;
    jbyteArray out = copy_out(env, text, strlen(text));
    financy_free(text);
    return out;
}

JNIEXPORT jbyteArray JNICALL BRIDGE(version)(JNIEnv *env, jobject self) {
    (void)self;
    return answer(env, financy_version());
}

JNIEXPORT jbyteArray JNICALL BRIDGE(open)(JNIEnv *env, jobject self, jbyteArray file, jbyteArray today) {
    (void)self;
    jsize length = 0;
    uint8_t *bytes = copy_in(env, file, &length);
    if (bytes == NULL) return NULL;
    char *day = (char *)copy_in(env, today, NULL);
    if (day == NULL) { free(bytes); return NULL; }
    jbyteArray out = answer(env, financy_open(bytes, length, day));
    free(day);
    free(bytes);
    return out;
}

JNIEXPORT jbyteArray JNICALL BRIDGE(demo)(JNIEnv *env, jobject self, jbyteArray today) {
    (void)self;
    char *day = (char *)copy_in(env, today, NULL);
    if (day == NULL) return NULL;
    jbyteArray out = answer(env, financy_demo(day));
    free(day);
    return out;
}

JNIEXPORT jbyteArray JNICALL BRIDGE(call)(JNIEnv *env, jobject self, jlong session, jbyteArray request) {
    (void)self;
    char *text = (char *)copy_in(env, request, NULL);
    if (text == NULL) return NULL;
    jbyteArray out = answer(env, financy_call(session, text));
    free(text);
    return out;
}

JNIEXPORT jbyteArray JNICALL BRIDGE(bytesToSave)(JNIEnv *env, jobject self, jlong session) {
    (void)self;
    int64_t length = 0;
    uint8_t *bytes = financy_bytes_to_save(session, &length);
    if (bytes == NULL) return NULL;
    jbyteArray out = copy_out(env, bytes, (size_t)length);
    financy_free_bytes(bytes);
    return out;
}

JNIEXPORT void JNICALL BRIDGE(close)(JNIEnv *env, jobject self, jlong session) {
    (void)env;
    (void)self;
    financy_close(session);
}
