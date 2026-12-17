package cc.aicode.flutter.askaide.askaide

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterFragmentActivity() {
    private val alias = "cc.aicode.aidea.v3"

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build())
        return generator.generateKey()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "cc.aicode.aidea/v3",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val prefs = getSharedPreferences(alias, MODE_PRIVATE)
                val slot = call.argument<String>("key").orEmpty()
                when (call.method) {
                    "support" -> result.success(noBackupFilesDir.canonicalPath)
                    "appVersion" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "read" -> {
                        val encoded = prefs.getString(slot, null)
                        result.success(encoded?.let {
                            val bytes = Base64.decode(it, Base64.NO_WRAP)
                            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                            cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes, 0, 12))
                            cipher.updateAAD(slot.toByteArray())
                            String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
                        })
                    }
                    "write" -> {
                        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                        cipher.init(Cipher.ENCRYPT_MODE, key(true))
                        cipher.updateAAD(slot.toByteArray())
                        check(cipher.iv.size == 12)
                        val bytes = cipher.iv + cipher.doFinal(requireNotNull(call.argument<String>("value")).toByteArray())
                        check(prefs.edit().putString(slot, Base64.encodeToString(bytes, Base64.NO_WRAP)).commit())
                        result.success(null)
                    }
                    "delete" -> {
                        check(prefs.edit().remove(slot).commit())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("storage", "Private storage unavailable", null)
            }
        }
    }
}
