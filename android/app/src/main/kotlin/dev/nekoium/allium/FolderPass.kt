package dev.nekoium.allium

import java.util.concurrent.CancellationException

/** One immutable ticket crosses the channel for the entire SAF pass, including queued calls. */
internal class FolderPass(private val ticket: Long) {
    companion object {
        // Mutated on the main thread only; read by the provider worker between operations.
        @Volatile var generation = 0L
            private set

        fun invalidate() { generation++ }
    }

    // A provider may block for longer than the remaining session. Check again
    // after it returns; an old query must never authorize a later deletion.
    fun <T> prune(candidates: Sequence<T>, cutoff: Long, modified: (T) -> Long, delete: (T) -> Unit) {
        for (candidate in candidates) {
            checkActive()
            if (modified(candidate) in 1 until cutoff) {
                checkActive()
                delete(candidate)
            }
        }
    }

    fun <T : Any> removeLegacy(query: () -> T?, matches: (T) -> Boolean, delete: (T) -> Unit) {
        checkActive()
        val document = query()
        checkActive()
        if (document != null && matches(document)) {
            checkActive()
            delete(document)
        }
    }

    fun checkActive() {
        if (ticket != generation) throw CancellationException("Folder pass ended")
    }
}
