package dev.nekoium.allium

import java.security.MessageDigest
import org.json.JSONObject

/** SAF may return a replacement document between the two provider calls. */
internal object LegacyConfig {
    private val id = Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")
    private val key = Regex("[A-Za-z0-9_-]{24,128}")
    private val fields = setOf("mode", "notifications", "backgroundSync", "backgroundSyncChosen", "folder", "port", "key", "peers")

    fun matches(bytes: ByteArray, digest: ByteArray): Boolean {
        if (bytes.size > 32 * 1024 * 1024 ||
            !MessageDigest.isEqual(digest, MessageDigest.getInstance("SHA-256").digest(bytes))) return false
        val root = try {
            JSONObject(bytes.toString(Charsets.UTF_8))
        } catch (_: org.json.JSONException) {
            return false
        }
        if (root.length() == 0) return false
        for (name in root.keys()) {
            val record = root.optJSONObject(name) ?: return false
            if (!id.matches(name) || record.keys().asSequence().any { it !in fields } ||
                !key.matches(record.optString("key")) || record.opt("mode") !in setOf("lan", "syncthing") ||
                record.opt("notifications") !is Boolean || record.optInt("port") !in 1..65535) return false
            val peers = record.optJSONArray("peers") ?: return false
            if (peers.length() > 64) return false
            for (index in 0 until peers.length()) {
                val peer = peers.optJSONObject(index) ?: return false
                if (peer.opt("address") !is String || !key.matches(peer.optString("key"))) return false
            }
        }
        return true
    }
}
