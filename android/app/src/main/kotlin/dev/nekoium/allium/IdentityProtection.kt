package dev.nekoium.allium

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object IdentityProtection {
    private const val alias = "allium.local.identity.v2"
    private const val provider = "AndroidKeyStore"

    fun register(messenger: BinaryMessenger, noBackupPath: String) {
        MethodChannel(messenger, "dev.nekoium.allium/identity").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "directory" -> result.success(noBackupPath)
                    "seal" -> result.success(seal(call.arguments as ByteArray))
                    "open" -> result.success(open(call.arguments as ByteArray))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("identity", "Cannot access protected Allium identity", null)
            }
        }
    }

    private fun existing() = KeyStore.getInstance(provider).apply { load(null) }
        .getKey(alias, null) as SecretKey?

    fun seal(bytes: ByteArray): ByteArray {
        val key = existing() ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, provider).run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        require(cipher.iv.size == 12)
        return cipher.iv + cipher.doFinal(bytes)
    }

    fun open(bytes: ByteArray): ByteArray {
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, requireNotNull(existing()), GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12)
    }
}
