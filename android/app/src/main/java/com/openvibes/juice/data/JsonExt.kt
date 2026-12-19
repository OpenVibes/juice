package com.openvibes.juice.data

import org.json.JSONArray
import org.json.JSONObject

fun json(vararg pairs: Pair<String, Any?>): JSONObject =
    JSONObject().apply {
        for ((k, v) in pairs) {
            if (v == null) put(k, JSONObject.NULL) else put(k, v)
        }
    }

fun JSONObject.str(key: String, default: String = ""): String =
    if (has(key) && !isNull(key)) optString(key, default) else default

fun JSONObject.optStr(key: String): String? =
    if (has(key) && !isNull(key)) optString(key).takeIf { it.isNotEmpty() } else null

fun JSONObject.bool(key: String, default: Boolean = false): Boolean =
    if (has(key) && !isNull(key)) optBoolean(key, default) else default

fun JSONObject.int(key: String, default: Int = 0): Int =
    if (has(key) && !isNull(key)) optInt(key, default) else default

fun JSONObject.long(key: String, default: Long = 0L): Long =
    if (has(key) && !isNull(key)) optLong(key, default) else default

fun JSONObject.dbl(key: String, default: Double = 0.0): Double =
    if (has(key) && !isNull(key)) {
        val v = optDouble(key, default)
        if (v.isNaN()) default else v
    } else default

fun JSONObject.optDbl(key: String): Double? =
    if (has(key) && !isNull(key)) {
        val v = optDouble(key, Double.NaN)
        if (v.isNaN()) null else v
    } else null

fun JSONObject.optIntOrNull(key: String): Int? =
    if (has(key) && !isNull(key)) optInt(key) else null

fun JSONObject.obj(key: String): JSONObject =
    optJSONObject(key) ?: JSONObject()

fun JSONObject.optObj(key: String): JSONObject? =
    if (has(key) && !isNull(key)) optJSONObject(key) else null

fun JSONObject.arr(key: String): JSONArray =
    optJSONArray(key) ?: JSONArray()

inline fun <T> JSONArray.mapObjects(transform: (JSONObject) -> T): List<T> {
    val out = ArrayList<T>(length())
    for (i in 0 until length()) {
        optJSONObject(i)?.let { out.add(transform(it)) }
    }
    return out
}

fun JSONArray.strings(): List<String> {
    val out = ArrayList<String>(length())
    for (i in 0 until length()) {
        if (!isNull(i)) out.add(optString(i))
    }
    return out
}

fun JSONArray.ints(): List<Int> {
    val out = ArrayList<Int>(length())
    for (i in 0 until length()) {
        if (!isNull(i)) out.add(optInt(i))
    }
    return out
}
