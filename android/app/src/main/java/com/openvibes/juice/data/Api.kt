package com.openvibes.juice.data

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONException
import org.json.JSONObject

class ApiError(val code: Int, message: String) : IOException(message)

sealed class StreamEvent {
    data object Connected : StreamEvent()
    data class ShelfChanged(val computerId: Int) : StreamEvent()
    data class Feed(val event: FeedEvent) : StreamEvent()
}

class Api(val base: String, val token: String? = null) {
    private fun request(path: String, params: Map<String, String> = emptyMap()): Request.Builder {
        val clean = path.trimStart('/')
        val url = "$base/api/v1/$clean".toHttpUrl().newBuilder()
        params.filterValues { it.isNotBlank() }.forEach { (k, v) -> url.addQueryParameter(k, v) }
        return Request.Builder()
            .url(url.build())
            .header("X-Juice-Client", "android")
            .apply { token?.let { header("Authorization", "Bearer $it") } }
    }

    private suspend fun callJson(req: Request): JSONObject =
        withContext(Dispatchers.IO) {
            client.newCall(req).execute().use { r ->
                val raw = r.body?.string().orEmpty()
                if (!r.isSuccessful) throw parseError(r.code, raw)
                try {
                    if (raw.isBlank()) JSONObject() else JSONObject(raw)
                } catch (e: JSONException) {
                    throw IOException("Server returned an unreadable Juice response.", e)
                }
            }
        }

    suspend fun get(path: String, params: Map<String, String> = emptyMap()): JSONObject =
        callJson(request(path, params).build())

    suspend fun post(path: String, body: JSONObject = JSONObject()): JSONObject =
        callJson(request(path).post(body.toString().toRequestBody(JSON_MEDIA)).build())

    suspend fun patch(path: String, body: JSONObject = JSONObject()): JSONObject =
        callJson(request(path).patch(body.toString().toRequestBody(JSON_MEDIA)).build())

    // --- Typed CONTRACT.md endpoints ---

    suspend fun health(): HealthResponse = HealthResponse.from(get("health"))

    suspend fun authState(): AuthState = AuthState.from(get("auth/state"))

    suspend fun login(email: String, password: String): AuthResult =
        AuthResult.from(post("auth/login", json("email" to email.trim(), "password" to password)))

    suspend fun register(email: String, password: String, name: String? = null): AuthResult =
        AuthResult.from(
            post(
                "auth/register",
                JSONObject().apply {
                    put("email", email.trim())
                    put("password", password)
                    if (!name.isNullOrBlank()) put("name", name.trim())
                },
            )
        )

    suspend fun logout() {
        runCatching { post("auth/logout", JSONObject()) }
    }

    suspend fun me(): User = User.from(get("me"))

    suspend fun shelf(): ShelfResponse = ShelfResponse.from(get("shelf"))

    suspend fun glass(id: String): GlassDetail = GlassDetail.from(get("glasses/${encodePath(id)}"))

    suspend fun history(glassId: String, hours: Int = 24): HistoryResponse =
        HistoryResponse.from(get("glasses/${encodePath(glassId)}/history", mapOf("hours" to hours.toString())))

    suspend fun patchGlass(
        id: String,
        hidden: Boolean? = null,
        order: Int? = null,
        cup: CupMode? = null,
        customName: String? = null,
        resetCustomName: Boolean = false,
    ): Glass {
        val body = JSONObject().apply {
            if (hidden != null) put("hidden", hidden)
            if (order != null) put("order", order)
            if (cup != null) put("cup", cup.wire)
            if (resetCustomName) put("custom_name", JSONObject.NULL)
            else if (customName != null) put("custom_name", customName)
        }
        return Glass.from(patch("glasses/${encodePath(id)}", body))
    }

    suspend fun feed(since: Long? = null, limit: Int = 50): FeedResponse {
        val params = LinkedHashMap<String, String>()
        if (since != null) params["since"] = since.toString()
        params["limit"] = limit.toString()
        return FeedResponse.from(get("feed", params))
    }

    suspend fun refresh(computerId: Int? = null): RefreshResponse {
        val body = if (computerId != null) json("computer_id" to computerId) else JSONObject()
        return RefreshResponse.from(post("refresh", body))
    }

    suspend fun settings(): Settings = Settings.from(get("settings"))

    suspend fun patchSettings(
        lowPercent: Int? = null,
        emptyText: String? = null,
        defaultCup: CupMode? = null,
        showAccounts: Boolean? = null,
        notify: NotifySettings? = null,
    ): Settings {
        val body = JSONObject().apply {
            if (lowPercent != null) put("low_percent", lowPercent)
            if (emptyText != null) put("empty_text", emptyText)
            if (defaultCup != null) put("default_cup", defaultCup.wire)
            if (showAccounts != null) put("show_accounts", showAccounts)
            if (notify != null) put("notify", notify.toJson())
        }
        return Settings.from(patch("settings", body))
    }

    /** Live SSE stream (`GET /api/v1/events/stream`) for real-time shelf and feed updates. */
    fun eventsStream(): Flow<StreamEvent> = callbackFlow {
        val req = request("events/stream")
            .header("Accept", "text/event-stream")
            .build()
        val call = streamClient.newCall(req)
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                close(e)
            }

            override fun onResponse(call: Call, response: Response) {
                try {
                    response.use { r ->
                        if (!r.isSuccessful) throw parseError(r.code, r.body?.string().orEmpty())
                        trySend(StreamEvent.Connected)
                        val src = r.body?.source() ?: throw IOException("Empty stream body")
                        var eventName = ""
                        val dataBuf = StringBuilder()
                        while (!call.isCanceled()) {
                            val line = src.readUtf8Line() ?: break
                            when {
                                line.startsWith(":") -> Unit // keep-alive comment
                                line.startsWith("event:") -> eventName = line.substringAfter(':').trim()
                                line.startsWith("data:") -> {
                                    if (dataBuf.isNotEmpty()) dataBuf.append('\n')
                                    dataBuf.append(line.substringAfter(':').trim())
                                }
                                line.isEmpty() -> {
                                    if (dataBuf.isNotEmpty()) {
                                        val payload = dataBuf.toString()
                                        dataBuf.setLength(0)
                                        runCatching { JSONObject(payload) }.getOrNull()?.let { obj ->
                                            when (eventName) {
                                                "shelf" -> trySend(StreamEvent.ShelfChanged(obj.int("computer_id")))
                                                "feed" -> trySend(StreamEvent.Feed(FeedEvent.from(obj)))
                                            }
                                        }
                                    }
                                    eventName = ""
                                }
                            }
                        }
                    }
                    close(IOException("Stream ended"))
                } catch (e: Exception) {
                    close(e)
                }
            }
        })
        awaitClose { call.cancel() }
    }

    private fun encodePath(segment: String): String =
        java.net.URLEncoder.encode(segment, "UTF-8").replace("+", "%20")

    private fun parseError(code: Int, raw: String): ApiError {
        val obj = runCatching { JSONObject(raw) }.getOrNull()
        val detail = obj?.optStr("detail") ?: "Server returned HTTP $code"
        return ApiError(code, detail)
    }

    companion object {
        private val JSON_MEDIA = "application/json".toMediaType()

        private val client = OkHttpClient.Builder()
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(20, TimeUnit.SECONDS)
            .callTimeout(40, TimeUnit.SECONDS)
            .build()

        private val streamClient = client.newBuilder()
            .readTimeout(60, TimeUnit.SECONDS)
            .callTimeout(0, TimeUnit.SECONDS)
            .build()

        fun normalize(raw: String): String {
            var s = raw.trim().trimEnd('/')
            if (s.isNotEmpty() && !s.startsWith("http://") && !s.startsWith("https://")) {
                s = "http://$s"
            }
            val url = s.toHttpUrl()
            require(
                url.username.isEmpty() &&
                    url.password.isEmpty() &&
                    url.query == null &&
                    url.fragment == null
            ) {
                "Enter the server address without credentials, query, or fragment."
            }
            return url.toString().trimEnd('/')
        }
    }
}
