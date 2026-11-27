package de.sonawane.transformation

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class GatewaySecrets(context: Context) {
    private val prefs = context.getSharedPreferences("gateway_credentials", Context.MODE_PRIVATE)
    private val alias = "transformation_gateway_aes_v1"

    private fun store(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(create: Boolean): SecretKey {
        val existing = store().getKey(alias, null) as? SecretKey
        if (existing != null) return existing
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "readGateway" -> result.success(read())
                "saveGateway" -> {
                    val fields = listOf("address", "id", "token").associateWith {
                        requireNotNull(call.argument<String>(it))
                    }
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key(true)) }
                    val ciphertext = cipher.doFinal(JSONObject(fields).toString().toByteArray(Charsets.UTF_8))
                    val packaged = Base64.encodeToString(cipher.iv + ciphertext, Base64.NO_WRAP)
                    check(prefs.edit().putString("credential", packaged).commit())
                    result.success(null)
                }
                "clearGateway" -> {
                    check(prefs.edit().remove("credential").commit())
                    store().deleteEntry(alias)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("secure_storage", "Secure gateway storage is unavailable.", null)
        }
    }

    private fun read(): Map<String, String>? {
        val packaged = prefs.getString("credential", null) ?: return null
        val bytes = Base64.decode(packaged, Base64.NO_WRAP)
        require(bytes.size > 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        }
        val decoded = JSONObject(cipher.doFinal(bytes.copyOfRange(12, bytes.size)).toString(Charsets.UTF_8))
        return listOf("address", "id", "token").associateWith(decoded::getString)
    }
}
