package com.openvibes.juice.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Encrypted session store backed by the Android Keystore (AES-256-GCM). */
class Store(context: Context) {
    private val appContext = context.applicationContext
    val prefs = appContext.getSharedPreferences("juice", Context.MODE_PRIVATE)

    val server: String get() = prefs.getString("server", "").orEmpty()
    val email: String get() = prefs.getString("email", "").orEmpty()
    val userName: String get() = prefs.getString("user_name", "").orEmpty()
    val userRole: String get() = prefs.getString("user_role", "member").orEmpty()
    val token: String? get() = prefs.getString("token", null)?.let(::decrypt)

    var livePolling: Boolean
        get() = prefs.getBoolean("live_polling", false)
        set(v) { prefs.edit().putBoolean("live_polling", v).apply() }

    var showHidden: Boolean
        get() = prefs.getBoolean("show_hidden", false)
        set(v) { prefs.edit().putBoolean("show_hidden", v).apply() }

    var askedNotifications: Boolean
        get() = prefs.getBoolean("asked_notifications", false)
        set(v) { prefs.edit().putBoolean("asked_notifications", v).apply() }

    /** Cached server notification settings so background workers know what to notify without extra calls. */
    var cachedSettings: Settings
        get() {
            val raw = prefs.getString("cached_settings", null) ?: return Settings()
            return runCatching { Settings.from(org.json.JSONObject(raw)) }.getOrDefault(Settings())
        }
        set(s) {
            val obj = json(
                "low_percent" to s.lowPercent,
                "empty_text" to s.emptyText,
                "default_cup" to s.defaultCup.wire,
                "show_accounts" to s.showAccounts,
                "notify" to s.notify.toJson(),
            )
            prefs.edit().putString("cached_settings", obj.toString()).apply()
        }

    fun api(): Api? {
        val s = server
        val t = token
        return if (s.isNotBlank() && !t.isNullOrBlank()) Api(s, t) else null
    }

    fun saveSession(base: String, result: AuthResult) {
        prefs.edit()
            .putString("server", base)
            .putString("token", encrypt(result.token))
            .putString("email", result.user.email)
            .putString("user_name", result.user.name)
            .putString("user_role", result.user.role)
            .commit()
    }

    fun clearSession() {
        val keepServer = server
        prefs.edit()
            .clear()
            .putString("server", keepServer)
            .commit()
    }

    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    private fun encrypt(plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, secretKey())
        return Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun decrypt(stored: String): String? =
        try {
            val raw = Base64.decode(stored, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, raw, 0, 12))
            String(c.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }

    companion object {
        private const val ALIAS = "juice-token"
    }
}
