package io.github.rjdestigter.financy.engine

import java.time.LocalDate
import org.json.JSONException
import org.json.JSONObject

/** An answer from the engine: `{"ok": true, "result": …}`, or a refusal with its code and a sentence to show. */
sealed interface Answer {
    data class Ok(val result: JSONObject) : Answer
    data class Refused(val code: String, val message: String) : Answer
}

/** The engine, as the app reaches it: the contract in docs/android.md, with days as `LocalDate` and answers parsed. */
interface Engine {
    /** The contract version this build of the engine speaks. */
    fun contract(): Int
    fun open(file: ByteArray, today: LocalDate): Answer
    fun demo(today: LocalDate): Answer
    fun call(session: Long, request: JSONObject): Answer
    /** The data file's bytes as the Mac writes them, or null for a session that isn't open. */
    fun bytesToSave(session: Long): ByteArray?
    fun close(session: Long)

    companion object {
        /** The contract version this app is written for. */
        const val CONTRACT = 1
    }
}

/** The engine compiled for Android, in libFinanceMobile.so. */
object NativeEngine : Engine {
    override fun contract(): Int =
        (answer(NativeBridge.version()) as? Answer.Ok)?.result?.optInt("contract", -1) ?: -1

    override fun open(file: ByteArray, today: LocalDate): Answer =
        answer(NativeBridge.open(file, today.toString().encodeToByteArray()))

    override fun demo(today: LocalDate): Answer = answer(NativeBridge.demo(today.toString().encodeToByteArray()))

    override fun call(session: Long, request: JSONObject): Answer =
        answer(NativeBridge.call(session, request.toString().encodeToByteArray()))

    override fun bytesToSave(session: Long): ByteArray? = NativeBridge.bytesToSave(session)

    override fun close(session: Long) = NativeBridge.close(session)

    private fun parse(bytes: ByteArray?): JSONObject? =
        bytes?.let { try { JSONObject(it.decodeToString()) } catch (e: JSONException) { null } }

    private fun answer(bytes: ByteArray?): Answer {
        val json = parse(bytes) ?: return Answer.Refused(INTERNAL, NO_ANSWER)
        json.optJSONObject("result")?.takeIf { json.optBoolean("ok") }?.let { return Answer.Ok(it) }
        val error = json.optJSONObject("error") ?: return Answer.Refused(INTERNAL, NO_ANSWER)
        return Answer.Refused(error.optString("code", INTERNAL), error.optString("message", NO_ANSWER))
    }

    private const val INTERNAL = "internal"
    private const val NO_ANSWER = "Financy's engine didn't give an answer it could read."
}
