package com.example.muse_app.d3

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * D3b only. Does not run the D3 seven-cell class and does not call RESET.
 * Numbers match src/d3 D3Protocol.
 */
private object D3bWire {
    const val PING = 1
    const val READ_ROWS = 7
    const val READ_STORE = 8
    const val WRITE_ROW = 10
    const val WRITE_STORE = 11
    const val READ_JOURNAL = 13
    const val PACKAGE = "com.example.muse_app"
    const val MAIN = "com.example.muse_app.d3.D3MainWriterService"
    const val ROW_ID = 88001
    const val ROW = "D3B_ROW_20261115"
    const val STORE = "D3B_STORE_20261115"
}

@RunWith(AndroidJUnit4::class)
class D3bPersistenceTest {
    @Test
    fun rowAndStoreSurviveProcessDeath() {
        val client = D3bClient(context(), D3bWire.MAIN)
        client.connect()
        val before = client.call(D3bWire.PING, Bundle())
        val pid = before.getInt("pid")
        Log.i("D3B", "persist pid=$pid uid=${before.getInt("uid")} db=${before.getString("dbPath")}")
        val wroteRow = client.call(
            D3bWire.WRITE_ROW,
            bundleOf(
                "rowId" to D3bWire.ROW_ID,
                "left" to D3bWire.ROW,
                "right" to D3bWire.ROW,
                "insert" to true,
                "busyMs" to 1000,
                "cell" to "D3B-1",
            ),
        )
        assertEquals("ok", wroteRow.getString("status"))
        assertTrue(wroteRow.getBoolean("committed"))
        val wroteStore = client.call(
            D3bWire.WRITE_STORE,
            bundleOf("storeValue" to D3bWire.STORE, "cell" to "D3B-1"),
        )
        assertEquals("ok", wroteStore.getString("status"))
        assertEquals(D3bWire.STORE, wroteStore.getString("diskValue"))
        Log.i("D3B", "WROTE pid=$pid row=${D3bWire.ROW} store=${D3bWire.STORE}")
        client.close()
    }
}

@RunWith(AndroidJUnit4::class)
class D3bPersistenceReadTest {
    @Test
    fun rowAndStoreStillPresentAfterProcessDeath() {
        val client = D3bClient(context(), D3bWire.MAIN)
        client.connect()
        val ping = client.call(D3bWire.PING, Bundle())
        val rows = client.call(D3bWire.READ_ROWS, bundleOf("cell" to "D3B-1")).getString("rows") ?: ""
        val store = client.call(D3bWire.READ_STORE, bundleOf("cell" to "D3B-1"))
        Log.i(
            "D3B",
            "READ pid=${ping.getInt("pid")} uid=${ping.getInt("uid")} rows=$rows disk=${store.getString("diskValue")} plugin=${store.getString("pluginValue")}",
        )
        assertNotEquals(22380, ping.getInt("pid"))
        assertEquals(10219, ping.getInt("uid"))
        assertTrue("row missing after death: $rows", rows.contains("id=${D3bWire.ROW_ID} left=${D3bWire.ROW} right=${D3bWire.ROW}"))
        assertEquals(D3bWire.STORE, store.getString("diskValue"))
        assertEquals(D3bWire.STORE, store.getString("pluginValue"))
        client.close()
    }
}

@RunWith(AndroidJUnit4::class)
class D3bCommitWatchTest {
    @Test
    fun killWhenRestoreLogShowsCommittedThenRecover() {
        val client = D3bClient(context(), D3bWire.MAIN)
        client.connect()
        val markers = InstrumentationRegistry.getInstrumentation().targetContext.getSharedPreferences("d3b_markers", Context.MODE_PRIVATE)
        assertTrue("could not reset marker preferences", markers.edit().clear().commit())
        val baseline = client.call(D3bWire.READ_JOURNAL, bundleOf("cell" to "D3B-2")).getString("payload") ?: ""
        val known = journalIds(baseline)
        assertTrue("could not save baseline", markers.edit().putString("baseline", baseline).commit())
        Log.i("D3B", "WATCHING known=${known.size}")
        var seenPending = false
        var killJournal = ""
        var freshId = ""
        val deadline = System.currentTimeMillis() + 150_000
        while (System.currentTimeMillis() < deadline) {
            val payload = try {
                client.call(D3bWire.READ_JOURNAL, bundleOf("cell" to "D3B-2"), 20_000).getString("payload") ?: ""
            } catch (error: AssertionError) {
                Log.i("D3B", "read failed ${error.message}")
                Thread.sleep(400)
                continue
            }
            if (payload.contains("state=pending")) {
                seenPending = true
            }
            val committed = journalLines(payload).firstOrNull { line ->
                val id = value(line, "id")
                id.isNotEmpty() && id !in known && line.contains("state=committed")
            }
            if (committed != null) {
                freshId = value(committed, "id")
                killJournal = payload
                val saved = markers.edit()
                    .putString("freshId", freshId)
                    .putString("killJournal", killJournal)
                    .commit()
                assertTrue("could not persist committed marker", saved)
                Log.i("D3B", "COMMITTED_SEEN id=$freshId pendingSeen=$seenPending")
                client.close()
                break
            }
            Thread.sleep(300)
        }
        assertTrue(
            "no new committed restore row within 150s. pendingSeen=$seenPending baselineIds=${known.size}\n$baseline",
            freshId.isNotEmpty(),
        )
        Log.i("D3B", "WATCH_DONE id=$freshId pendingSeen=$seenPending")
        assertTrue(killJournal.contains("state=committed"))
    }
}

@RunWith(AndroidJUnit4::class)
class D3bJournalAfterRestartTest {
    @Test
    fun committedRowAndCountsSurviveRestart() {
        val markers = InstrumentationRegistry.getInstrumentation().targetContext.getSharedPreferences("d3b_markers", Context.MODE_PRIVATE)
        val freshId = markers.getString("freshId", "") ?: ""
        val kill = markers.getString("killJournal", "") ?: ""
        assertTrue("missing committed marker: $freshId", freshId.isNotEmpty())
        assertTrue("missing committed journal", kill.contains("state=committed"))
        val client = D3bClient(context(), D3bWire.MAIN)
        client.connect()
        val after = client.call(D3bWire.READ_JOURNAL, bundleOf("cell" to "D3B-2"), 20_000).getString("payload") ?: ""
        Log.i("D3B", "AFTER\n$after")
        client.close()
        val afterLine = journalLines(after).firstOrNull { value(it, "id") == freshId }
        assertTrue("committed id missing after restart: $freshId\n$after", afterLine != null && afterLine.contains("state=committed"))
        assertTrue("integrity not ok\n$after", after.contains("integrity=ok"))
        for (key in listOf("count_cards", "count_conversations", "count_messages", "count_worldbooks", "count_scenarios", "walknovel")) {
            assertEquals(key, value(kill, key), value(after, key))
        }
    }
}

private fun context(): Context = InstrumentationRegistry.getInstrumentation().context

private fun bundleOf(vararg pairs: Pair<String, Any?>): Bundle {
    val bundle = Bundle()
    for ((key, value) in pairs) {
        when (value) {
            is String -> bundle.putString(key, value)
            is Int -> bundle.putInt(key, value)
            is Boolean -> bundle.putBoolean(key, value)
            null -> Unit
            else -> error("unsupported extra $key")
        }
    }
    return bundle
}

private fun journalLines(payload: String): List<String> {
    return payload.lineSequence().filter { it.startsWith("id=") }.toList()
}

private fun journalIds(payload: String): Set<String> {
    return journalLines(payload).map { value(it, "id") }.filter { it.isNotEmpty() }.toSet()
}

private fun value(text: String, key: String): String {
    val match = Regex("""(?:^|\n)$key=(\S+)""").find(text) ?: return ""
    return match.groupValues[1]
}

private class D3bClient(private val context: Context, private val className: String) {
    private val thread = HandlerThread("d3b-reply").apply { start() }
    private val pending = ConcurrentHashMap<Int, CompletableFuture<Bundle>>()
    private val ids = AtomicInteger()
    private val replies = Messenger(
        Handler(thread.looper) { message ->
            pending.remove(message.arg1)?.complete(message.data ?: Bundle())
            true
        },
    )
    private val connected = CountDownLatch(1)
    private var remote: Messenger? = null
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            remote = Messenger(service)
            connected.countDown()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            remote = null
        }
    }

    fun connect() {
        val intent = Intent().setClassName(D3bWire.PACKAGE, className)
        val bound = context.bindService(intent, connection, Context.BIND_AUTO_CREATE)
        assertTrue("bind failed", bound)
        assertTrue("bind timed out", connected.await(30, TimeUnit.SECONDS))
    }

    fun call(what: Int, extras: Bundle, timeoutMs: Long = 30_000): Bundle {
        val id = ids.incrementAndGet()
        val future = CompletableFuture<Bundle>()
        pending[id] = future
        val message = Message.obtain()
        message.what = what
        message.arg1 = id
        message.replyTo = replies
        message.data = Bundle(extras)
        val target = remote ?: error("not connected")
        target.send(message)
        return try {
            future.get(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (error: Exception) {
            pending.remove(id)
            throw AssertionError("call $what failed: ${error.javaClass.simpleName}", error)
        }
    }

    fun close() {
        try {
            context.unbindService(connection)
        } catch (_: Exception) {
        }
        thread.quitSafely()
    }
}
