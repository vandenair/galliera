package com.example.galliera

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Channel `galliera/vault_security` (F10a-lib Private Vault):
 * - `setSecureScreen` {enabled}: aktif/nonaktifkan `FLAG_SECURE` agar
 *   screenshot & preview Recent Apps diblokir saat berada di dalam Brankas.
 * - `canAuthenticateBiometric`: cek ketersediaan biometrik perangkat.
 * - `enrollBiometricKey` {masterKey}: konfirmasi biometrik lalu bungkus
 *   Master Key 32-byte memakai kunci AES-256-GCM di Android Keystore.
 * - `unlockWithBiometric` {ciphertext, iv}: konfirmasi biometrik lalu buka
 *   bungkus Master Key 32-byte (null bila gagal / Keystore terinvalidasi).
 * - `clearBiometricKey`: hapus kunci wrapper dari Android Keystore.
 */
class VaultSecurityHandler(private val activity: FragmentActivity) :
    MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())
    private val authenticators =
        BiometricManager.Authenticators.BIOMETRIC_STRONG or
            BiometricManager.Authenticators.BIOMETRIC_WEAK

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setSecureScreen" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                main.post {
                    runCatching {
                        if (enabled) {
                            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(null)
                }
            }
            "canAuthenticateBiometric" -> {
                val can = runCatching {
                    BiometricManager.from(activity).canAuthenticate(authenticators) ==
                        BiometricManager.BIOMETRIC_SUCCESS
                }.getOrDefault(false)
                result.success(can)
            }
            "enrollBiometricKey" -> {
                val masterKey = call.argument<ByteArray>("masterKey")
                if (masterKey == null || masterKey.size != 32) {
                    result.success(null)
                    return
                }
                val keyCopy = masterKey.copyOf()
                main.post { showEnrollPrompt(keyCopy, result) }
            }
            "unlockWithBiometric" -> {
                val ctB64 = call.argument<String>("ciphertext")
                val ivB64 = call.argument<String>("iv")
                if (ctB64.isNullOrEmpty() || ivB64.isNullOrEmpty()) {
                    result.success(null)
                    return
                }
                main.post { showUnlockPrompt(ctB64, ivB64, result) }
            }
            "clearBiometricKey" -> {
                runCatching { deleteKeystoreKey() }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun showEnrollPrompt(masterKey: ByteArray, result: MethodChannel.Result) {
        var settled = false
        fun finish(value: Map<String, String>?) {
            if (settled) return
            settled = true
            masterKey.fill(0)
            result.success(value)
        }

        val executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authResult: BiometricPrompt.AuthenticationResult,
                ) {
                    val wrapped = runCatching {
                        val secret = getOrCreateKeystoreKey()
                        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                        cipher.init(Cipher.ENCRYPT_MODE, secret)
                        val ct = cipher.doFinal(masterKey)
                        val iv = cipher.iv
                        mapOf(
                            "ciphertext" to Base64.encodeToString(ct, Base64.NO_WRAP),
                            "iv" to Base64.encodeToString(iv, Base64.NO_WRAP),
                        )
                    }.getOrNull()
                    finish(wrapped)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    finish(null)
                }
            },
        )

        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Aktifkan sidik jari / biometrik")
            .setSubtitle("Konfirmasi untuk membuka Brankas Pribadi dengan cepat")
            .setNegativeButtonText("Batal")
            .setAllowedAuthenticators(authenticators)
            .build()

        runCatching { prompt.authenticate(info) }.onFailure { finish(null) }
    }

    private fun showUnlockPrompt(
        ciphertextB64: String,
        ivB64: String,
        result: MethodChannel.Result,
    ) {
        var settled = false
        fun finish(value: ByteArray?) {
            if (settled) return
            settled = true
            result.success(value)
        }

        val executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authResult: BiometricPrompt.AuthenticationResult,
                ) {
                    val plain = runCatching {
                        val secret = loadKeystoreKey() ?: return@runCatching null
                        val ct = Base64.decode(ciphertextB64, Base64.NO_WRAP)
                        val iv = Base64.decode(ivB64, Base64.NO_WRAP)
                        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                        cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, iv))
                        val out = cipher.doFinal(ct)
                        if (out.size == 32) out else {
                            out.fill(0)
                            null
                        }
                    }.getOrNull()
                    finish(plain)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    finish(null)
                }
            },
        )

        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Buka Brankas Pribadi")
            .setNegativeButtonText("Gunakan PIN")
            .setAllowedAuthenticators(authenticators)
            .build()

        runCatching { prompt.authenticate(info) }.onFailure { finish(null) }
    }

    private fun getOrCreateKeystoreKey(): SecretKey {
        deleteKeystoreKey()
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE_PROVIDER,
        )
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setUnlockedDeviceRequired(false)
        }
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun loadKeystoreKey(): SecretKey? {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val entry = ks.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        return entry?.secretKey
    }

    private fun deleteKeystoreKey() {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        if (ks.containsAlias(KEY_ALIAS)) {
            ks.deleteEntry(KEY_ALIAS)
        }
    }

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "galliera_vault_bio_wrap_v1"
        private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
    }
}
