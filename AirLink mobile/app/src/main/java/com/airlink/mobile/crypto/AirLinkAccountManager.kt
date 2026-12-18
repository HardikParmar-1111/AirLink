package com.airlink.mobile.crypto

import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.util.Base64
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Zero-Knowledge AirLink Account Manager (Phase 1).
 *
 * Derives a deterministic 256-bit account secret from Name + Password using PBKDF2-HMAC-SHA256
 * (100,000 rounds, salt "AirLink-v1:<lowercase_name>") so Mac and Android produce the exact
 * same account identity with zero cloud or third-party servers.
 */
object AirLinkAccountManager {
    private const val PREFS_NAME = "airlink_account"
    private const val KEY_ACCOUNT_SECRET = "account_master_secret"
    private const val KEY_ACCOUNT_NAME = "account_display_name"
    private const val KEY_ACCOUNT_USERNAME = "account_username"

    fun saveAccountName(context: Context, name: String) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ACCOUNT_NAME, name.trim())
            .apply()
    }

    fun getAccountName(context: Context): String {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ACCOUNT_NAME, null)
            ?.takeIf { it.isNotBlank() } ?: android.os.Build.MODEL
    }

    fun saveAccountUsername(context: Context, username: String) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ACCOUNT_USERNAME, username.trim().lowercase())
            .apply()
    }

    fun getAccountUsername(context: Context): String {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ACCOUNT_USERNAME, null) ?: ""
    }

    fun saveAccountSecret(context: Context, base64Secret: String) {
        if (base64Secret.isBlank()) return
        val decoded = try {
            Base64.decode(base64Secret, Base64.DEFAULT)
        } catch (_: Throwable) {
            return
        }
        if (decoded.size != 32) return
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ACCOUNT_SECRET, base64Secret.trim())
            .apply()
    }

    fun getAccountSecretBytes(context: Context): ByteArray? {
        val b64 = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ACCOUNT_SECRET, null) ?: return null
        return try {
            val bytes = Base64.decode(b64, Base64.DEFAULT)
            if (bytes.size == 32) bytes else null
        } catch (_: Throwable) {
            null
        }
    }

    fun hasAccount(context: Context): Boolean =
        getAccountSecretBytes(context) != null && getAccountUsername(context).isNotBlank()

    fun getAccountSecretBase64(context: Context): String? =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ACCOUNT_SECRET, null)

    fun getAccountFingerprint(context: Context): String? {
        val secret = getAccountSecretBytes(context) ?: return null
        val digest = MessageDigest.getInstance("SHA-256").digest(secret)
        val hex = digest.take(4).joinToString("") { "%02X".format(it) }
        return "AL-${hex.take(4)}-${hex.takeLast(4)}"
    }

    fun signInOrCreateAccount(context: Context, displayName: String, username: String, password: String): Boolean {
        val cleanUser = username.trim().lowercase()
        val cleanDisplay = displayName.trim()
        if (cleanUser.isEmpty() || password.isEmpty()) return false
        return try {
            val salt = "AirLink-v1:$cleanUser".toByteArray(Charsets.UTF_8)
            val spec = PBEKeySpec(password.toCharArray(), salt, 100_000, 256)
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            val derived = factory.generateSecret(spec).encoded
            spec.clearPassword()
            if (derived.size != 32) return false
            val b64 = Base64.encodeToString(derived, Base64.NO_WRAP)
            saveAccountUsername(context, cleanUser)
            saveAccountName(context, if (cleanDisplay.isNotEmpty()) cleanDisplay else cleanUser)
            saveAccountSecret(context, b64)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun createNewAccount(context: Context): String {
        val bytes = ByteArray(32)
        SecureRandom().nextBytes(bytes)
        val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
        saveAccountSecret(context, b64)
        return b64
    }

    fun clearAccount(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_ACCOUNT_SECRET)
            .remove(KEY_ACCOUNT_NAME)
            .remove(KEY_ACCOUNT_USERNAME)
            .apply()
    }

    /**
     * Prompts Fingerprint / Face / Device PIN on Android (API 28+).
     * Falls back gracefully if device lockscreen/biometric isn't configured.
     */
    fun authenticateBiometrics(
        context: Context,
        title: String,
        subtitle: String,
        onResult: (Boolean) -> Unit
    ) {
        val keyguard = context.getSystemService(KeyguardManager::class.java)
        if (keyguard != null && !keyguard.isDeviceSecure) {
            onResult(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            onResult(true)
            return
        }
        try {
            val builder = BiometricPrompt.Builder(context)
                .setTitle(title)
                .setSubtitle(subtitle)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                @Suppress("DEPRECATION")
                builder.setDeviceCredentialAllowed(true)
            } else {
                builder.setNegativeButton("Cancel", context.mainExecutor) { _, _ ->
                    onResult(false)
                }
            }

            val prompt = builder.build()
            prompt.authenticate(
                CancellationSignal(),
                context.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                        onResult(true)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                        onResult(false)
                    }

                    override fun onAuthenticationFailed() {
                        // System prompt remains open for retry
                    }
                }
            )
        } catch (_: Throwable) {
            onResult(true)
        }
    }

    fun isTagMatching(context: Context, tag: String?): Boolean {
        if (tag.isNullOrBlank()) return false
        val secret = getAccountSecretBytes(context) ?: return false
        val currentBucket = (System.currentTimeMillis() / 1000L) / 300L
        for (offset in -1L..1L) {
            val expected = hmacSha256Hex(secret, "${currentBucket + offset}").take(16)
            if (expected.equals(tag.trim(), ignoreCase = true)) {
                return true
            }
        }
        return false
    }

    fun createAccountProof(context: Context, deviceId: String): Pair<Long, String>? {
        val secret = getAccountSecretBytes(context) ?: return null
        val ts = System.currentTimeMillis() / 1000L
        val proof = hmacSha256Hex(secret, "$deviceId:$ts")
        return ts to proof
    }

    private fun hmacSha256Hex(keyBytes: ByteArray, message: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(keyBytes, "HmacSHA256"))
        val digest = mac.doFinal(message.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }
}
