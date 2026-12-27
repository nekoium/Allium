package dev.nekoium.allium

import java.util.concurrent.CancellationException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS

// Deterministically suspend a single provider operation across Stop AND restart.
private fun interrupt(duringDelete: Boolean) {
    val worker = Executors.newSingleThreadExecutor()
    val entered = CountDownLatch(1)
    val resume = CountDownLatch(1)
    val calls = mutableListOf<String>()
    val pass = FolderPass(FolderPass.generation)
    fun block() {
        entered.countDown()
        check(resume.await(10, SECONDS))
    }
    try {
        val stale = worker.submit<Boolean> {
            try {
                pass.prune(sequenceOf(1, 2), 100, modified = {
                    calls += "query $it"
                    if (!duringDelete) block()
                    10L
                }, delete = {
                    calls += "delete $it"
                    if (duringDelete) block()
                })
                false
            } catch (_: CancellationException) {
                true
            }
        }
        check(entered.await(10, SECONDS))
        FolderPass.invalidate() // Stop or timeout
        FolderPass.invalidate() // New session before the blocked operation returns
        resume.countDown()
        check(stale.get(10, SECONDS))
        check(calls == if (duringDelete) listOf("query 1", "delete 1") else listOf("query 1"))
        // A delayed channel message carrying the stale generation is also rejected.
        check(runCatching { pass.checkActive() }.exceptionOrNull() is CancellationException)
        val fresh = FolderPass(FolderPass.generation)
        val deleted = mutableListOf<Long>()
        fresh.prune(sequenceOf(0L, 1L, 100L, 101L), 100, { it }, { deleted += it })
        check(deleted == listOf(1L))
        println("PASS interrupted ${calls.last()}; stale work cancelled, fresh pass completed")
    } finally {
        resume.countDown()
        worker.shutdownNow()
    }
}

private fun interruptLegacy(duringRead: Boolean) {
    val worker = Executors.newSingleThreadExecutor()
    val entered = CountDownLatch(1)
    val resume = CountDownLatch(1)
    val calls = mutableListOf<String>()
    fun block() {
        entered.countDown()
        check(resume.await(10, SECONDS))
    }
    fun cleanup(pass: FolderPass) = pass.removeLegacy(query = {
        calls += "query"
        if (!duringRead) block()
        "config.json"
    }, matches = {
        calls += "read"
        if (duringRead) block()
        true
    }, delete = { calls += "delete" })
    try {
        val old = FolderPass(FolderPass.generation)
        val stale = worker.submit<Boolean> {
            runCatching { cleanup(old) }.exceptionOrNull() is CancellationException
        }
        check(entered.await(10, SECONDS))
        FolderPass.invalidate() // Stop
        FolderPass.invalidate() // immediate restart
        val fresh = FolderPass(FolderPass.generation)
        resume.countDown()
        check(stale.get(10, SECONDS))
        check(calls == if (duringRead) listOf("query", "read") else listOf("query"))
        println("PASS legacy ${calls.last()} interrupted; stale cleanup cancelled")
        calls.clear()
        cleanup(fresh)
        check(calls == listOf("query", "read", "delete"))
    } finally {
        resume.countDown()
        worker.shutdownNow()
    }
}

fun main() {
    interruptLegacy(duringRead = false)
    interruptLegacy(duringRead = true)
    interrupt(duringDelete = false)
    interrupt(duringDelete = true)
}
