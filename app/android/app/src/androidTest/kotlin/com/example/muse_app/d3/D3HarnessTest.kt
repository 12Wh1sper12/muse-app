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
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Orchestrates two writers inside com.example.muse_app. This process only binds,
 * barriers, and reads replies. It does not open muse.db or FlutterSecureStorage.
 *
 * Numbers match src/d3 D3Protocol. The test APK cannot load the app class.
 */
private object Wire {
    const val PING = 1
    const val RESET = 2
    const val ENTER = 3
    const val PROCEED = 4
    const val HOLD = 5
    const val RELEASE = 6
    const val READ_ROWS = 7
    const val READ_STORE = 8
    const val INTEGRITY = 9
    const val WRITE_ROW = 10
    const val WRITE_STORE = 11

    const val OLD = "D3_SENTINEL_OLD_COMPLETE"
    const val MAIN = "D3_SENTINEL_MAIN_COMPLETE"
    const val SIDE = "D3_SENTINEL_SIDE_COMPLETE"
    const val FAULT = "D3_SENTINEL_FAULT_PARTIAL"
    const val PACKAGE = "com.example.muse_app"
    const val ALIAS = "com.example.muse_app.FlutterSecureStoragePluginKey"
}

@RunWith(AndroidJUnit4::class)
class D3HarnessTest {
    companion object {
        private var mainClient: WriterClient? = null
        private var sideClient: WriterClient? = null
        private var originMainPid = 0
        private var originSidePid = 0

        private fun main(): WriterClient = mainClient ?: error("main writer is not connected")
        private fun side(): WriterClient = sideClient ?: error("side writer is not connected")

        @AfterClass
        @JvmStatic
        fun disconnect() {
            mainClient?.close()
            sideClient?.close()
            mainClient = null
            sideClient = null
        }
    }

    @Before
    fun connectAndProveBothAlive() {
        if (mainClient == null || sideClient == null) {
            val context = InstrumentationRegistry.getInstrumentation().context
            mainClient = WriterClient(context, "$PACKAGE_MAIN")
            sideClient = WriterClient(context, "com.example.muse_app.d3.D3SideWriterService")
            mainClient!!.connect()
            sideClient!!.connect()
        }
        val mainPing = main().call(Wire.PING, Bundle())
        val sidePing = side().call(Wire.PING, Bundle())
        assertWriterPair(mainPing, sidePing)
        if (originMainPid == 0) {
            originMainPid = mainPing.getInt("pid")
            originSidePid = sidePing.getInt("pid")
        } else {
            assertEquals(originMainPid, mainPing.getInt("pid"))
            assertEquals(originSidePid, sidePing.getInt("pid"))
        }
    }

    @After
    fun releaseParkedWork() {
        listOf(
            { mainClient?.call(Wire.PROCEED, bundleOf("cancel" to true), timeoutMs = 20_000) },
            { sideClient?.call(Wire.PROCEED, bundleOf("cancel" to true), timeoutMs = 20_000) },
            { mainClient?.call(Wire.RELEASE, Bundle(), timeoutMs = 20_000) },
            { sideClient?.call(Wire.RELEASE, Bundle(), timeoutMs = 20_000) },
        ).forEach { call ->
            try {
                call()
            } catch (_: Exception) {
            }
        }
    }

    private fun pingBoth(): Pair<Bundle, Bundle> {
        val mainPing = main().call(Wire.PING, Bundle())
        val sidePing = side().call(Wire.PING, Bundle())
        assertWriterPair(mainPing, sidePing)
        assertEquals(originMainPid, mainPing.getInt("pid"))
        assertEquals(originSidePid, sidePing.getInt("pid"))
        return mainPing to sidePing
    }

    private fun assertStillOriginalPids() {
        pingBoth()
    }

    @Test
    fun d3_1_concurrentUpdateLastWriter() {
        main().call(Wire.RESET, resetRow(cell = "D3-1", id = 1, left = Wire.OLD, right = Wire.OLD))
        val mainEntered = future { main().call(Wire.ENTER, rowOp("D3-1", 1, Wire.MAIN, Wire.MAIN)) }
        val sideEntered = future { side().call(Wire.ENTER, rowOp("D3-1", 1, Wire.SIDE, Wire.SIDE)) }
        val enteredMain = mainEntered.get(30, TimeUnit.SECONDS)
        val enteredSide = sideEntered.get(30, TimeUnit.SECONDS)
        assertEquals("ENTERED", enteredMain.getString("phase"))
        assertEquals("ENTERED", enteredSide.getString("phase"))
        assertWriterPair(enteredMain, enteredSide)

        val mainDone = future { main().call(Wire.PROCEED, bundleOf("cell" to "D3-1")) }
        val sideDone = future { side().call(Wire.PROCEED, bundleOf("cell" to "D3-1")) }
        val doneMain = mainDone.get(60, TimeUnit.SECONDS)
        val doneSide = sideDone.get(60, TimeUnit.SECONDS)
        assertOkCommitted(doneMain)
        assertOkCommitted(doneSide)
        assertOverlap(enteredMain, doneMain, enteredSide, doneSide)
        assertEquals(originMainPid, doneMain.getInt("pid"))
        assertEquals(originSidePid, doneSide.getInt("pid"))

        val expected = laterPayload(doneMain, doneSide)
        val read = main().call(Wire.READ_ROWS, bundleOf("cell" to "D3-1"))
        val pair = row(read.getString("rows") ?: "", 1)
        assertExact(pair, expected)
        val integrity = main().call(Wire.INTEGRITY, bundleOf("cell" to "D3-1"))
        assertEquals("ok", integrity.getString("status"))
        assertEquals("ok", integrity.getString("payload"))
        assertStillOriginalPids()
    }

    @Test
    fun d3_2_uncommittedInsertIsInvisible() {
        main().call(Wire.RESET, resetRow(cell = "D3-2", id = 0, left = "", right = ""))
        val held = main().call(
            Wire.HOLD,
            bundleOf(
                "cell" to "D3-2",
                "target" to "insert",
                "rowId" to 201,
                "left" to Wire.MAIN,
                "right" to Wire.MAIN,
                "exclusive" to false,
                "commitOnRelease" to false,
            ),
        )
        assertEquals("HELD", held.getString("phase"))
        val during = side().call(Wire.READ_ROWS, bundleOf("cell" to "D3-2"))
        val duringPings = pingBoth()
        assertFalse(
            "uncommitted id=201 was visible: ${during.getString("rows")}",
            (during.getString("rows") ?: "").contains("id=201"),
        )
        assertTrue(during.getLong("elapsedRealtimeNanos") > held.getLong("elapsedRealtimeNanos"))
        assertNotEquals(duringPings.first.getInt("pid"), duringPings.second.getInt("pid"))
        assertEquals(duringPings.first.getInt("uid"), duringPings.second.getInt("uid"))
        assertEquals(duringPings.first.getString("dbPath"), duringPings.second.getString("dbPath"))
        assertTrue((duringPings.first.getString("dbPath") ?: "").endsWith("/app_flutter/muse.db"))
        assertEquals(originMainPid, held.getInt("pid"))
        assertEquals(originSidePid, during.getInt("pid"))
        assertEquals(originMainPid, duringPings.first.getInt("pid"))
        assertEquals(originSidePid, duringPings.second.getInt("pid"))

        val released = main().call(Wire.RELEASE, bundleOf("cell" to "D3-2"))
        assertEquals("RELEASED", released.getString("phase"))
        assertEquals("ok", released.getString("status"))
        assertFalse(released.getBoolean("committed"))
        assertTrue(during.getLong("elapsedRealtimeNanos") < released.getLong("elapsedRealtimeNanos"))
        val rolledBack = side().call(Wire.READ_ROWS, bundleOf("cell" to "D3-2")).getString("rows") ?: ""
        assertFalse("rolled-back id=201 still visible: $rolledBack", rolledBack.contains("id=201"))

        val mainEntered = future {
            main().call(
                Wire.ENTER,
                bundleOf(
                    "cell" to "D3-2",
                    "after" to "row",
                    "insert" to true,
                    "rowId" to 202,
                    "left" to Wire.MAIN,
                    "right" to Wire.MAIN,
                    "busyMs" to 8_000,
                ),
            )
        }
        val sideEntered = future {
            side().call(
                Wire.ENTER,
                bundleOf(
                    "cell" to "D3-2",
                    "after" to "row",
                    "insert" to true,
                    "rowId" to 203,
                    "left" to Wire.SIDE,
                    "right" to Wire.SIDE,
                    "busyMs" to 8_000,
                ),
            )
        }
        val enteredMain = mainEntered.get(30, TimeUnit.SECONDS)
        val enteredSide = sideEntered.get(30, TimeUnit.SECONDS)
        assertEquals("ENTERED", enteredMain.getString("phase"))
        assertEquals("ENTERED", enteredSide.getString("phase"))
        assertWriterPair(enteredMain, enteredSide)

        val mainDone = future { main().call(Wire.PROCEED, bundleOf("cell" to "D3-2")) }
        val sideDone = future { side().call(Wire.PROCEED, bundleOf("cell" to "D3-2")) }
        val doneMain = mainDone.get(60, TimeUnit.SECONDS)
        val doneSide = sideDone.get(60, TimeUnit.SECONDS)
        assertEquals("COMMITTED", doneMain.getString("phase"))
        assertEquals("COMMITTED", doneSide.getString("phase"))
        assertOkCommitted(doneMain)
        assertOkCommitted(doneSide)
        assertNotEquals(doneMain.getInt("pid"), doneSide.getInt("pid"))
        assertEquals(originMainPid, doneMain.getInt("pid"))
        assertEquals(originSidePid, doneSide.getInt("pid"))
        assertOverlap(enteredMain, doneMain, enteredSide, doneSide)
        val mainCommittedAt = doneMain.getLong("committedAt")
        val sideCommittedAt = doneSide.getLong("committedAt")
        assertTrue("commit timestamps tied at $mainCommittedAt", mainCommittedAt != sideCommittedAt)
        assertTrue(enteredMain.getLong("elapsedRealtimeNanos") < doneMain.getLong("elapsedRealtimeNanos"))
        assertTrue(enteredMain.getLong("elapsedRealtimeNanos") < doneSide.getLong("elapsedRealtimeNanos"))
        assertTrue(enteredSide.getLong("elapsedRealtimeNanos") < doneMain.getLong("elapsedRealtimeNanos"))
        assertTrue(enteredSide.getLong("elapsedRealtimeNanos") < doneSide.getLong("elapsedRealtimeNanos"))

        val rows = main().call(Wire.READ_ROWS, bundleOf("cell" to "D3-2")).getString("rows") ?: ""
        val lines = rows.lineSequence().filter { it.startsWith("id=") }.toList()
        assertEquals("expected exactly two committed rows in [$rows]", 2, lines.size)
        assertExact(row(rows, 202), Wire.MAIN)
        assertExact(row(rows, 203), Wire.SIDE)
        val mainLine = lines.first { it.startsWith("id=202 ") }
        val sideLine = lines.first { it.startsWith("id=203 ") }
        assertTrue(mainLine.startsWith("id=202 left=${Wire.MAIN} right=${Wire.MAIN} role=main at="))
        assertTrue(sideLine.startsWith("id=203 left=${Wire.SIDE} right=${Wire.SIDE} role=side at="))
        assertTrue(Regex(""" at=\d+$""").containsMatchIn(mainLine))
        assertTrue(Regex(""" at=\d+$""").containsMatchIn(sideLine))
        assertFalse(rows.contains("id=201"))
        assertStillOriginalPids()
    }

    @Test
    fun d3_3_readDuringWriteSeesCompleteRow() {
        main().call(Wire.RESET, resetRow(cell = "D3-3", id = 1, left = Wire.OLD, right = Wire.OLD))
        val held = main().call(
            Wire.HOLD,
            bundleOf(
                "cell" to "D3-3",
                "target" to "update",
                "rowId" to 1,
                "left" to Wire.MAIN,
                "right" to Wire.MAIN,
                "exclusive" to false,
            ),
        )
        assertEquals("HELD", held.getString("phase"))
        assertTrue(held.getBoolean("walEnabled"))
        val during = side().call(Wire.READ_ROWS, bundleOf("cell" to "D3-3"))
        val duringRows = during.getString("rows") ?: ""
        assertExact(row(duringRows, 1), Wire.OLD)
        assertFalse(duringRows.contains(Wire.MAIN))
        assertTrue(during.getLong("elapsedRealtimeNanos") > held.getLong("elapsedRealtimeNanos"))
        pingBoth()

        val released = main().call(Wire.RELEASE, bundleOf("cell" to "D3-3"))
        assertOkCommitted(released)
        assertTrue(during.getLong("elapsedRealtimeNanos") < released.getLong("elapsedRealtimeNanos"))
        val after = side().call(Wire.READ_ROWS, bundleOf("cell" to "D3-3")).getString("rows") ?: ""
        assertExact(row(after, 1), Wire.MAIN)
        assertFalse(after.contains("${Wire.OLD}"))
        assertStillOriginalPids()
    }

    @Test
    fun d3_4_lockBusyIsReported() {
        main().call(Wire.RESET, resetRow(cell = "D3-4", id = 1, left = Wire.OLD, right = Wire.OLD))
        val held = main().call(
            Wire.HOLD,
            bundleOf(
                "cell" to "D3-4",
                "target" to "update",
                "rowId" to 1,
                "left" to Wire.MAIN,
                "right" to Wire.MAIN,
                "exclusive" to true,
            ),
        )
        assertEquals("HELD", held.getString("phase"))
        val busy = side().call(
            Wire.WRITE_ROW,
            bundleOf(
                "cell" to "D3-4",
                "rowId" to 1,
                "left" to Wire.SIDE,
                "right" to Wire.SIDE,
                "busyMs" to 400,
            ),
            timeoutMs = 30_000,
        )
        assertBusy(busy)
        assertEquals(originSidePid, busy.getInt("pid"))
        pingBoth()
        val released = main().call(Wire.RELEASE, bundleOf("cell" to "D3-4"))
        assertOkCommitted(released)
        val rows = side().call(Wire.READ_ROWS, bundleOf("cell" to "D3-4")).getString("rows") ?: ""
        assertExact(row(rows, 1), Wire.MAIN)
        assertFalse(rows.contains(Wire.SIDE))
        assertStillOriginalPids()
    }

    @Test
    fun d3_5_secureStoreLastWriter() {
        main().call(Wire.RESET, resetStore(cell = "D3-5", value = Wire.OLD))
        val mainEntered = future { main().call(Wire.ENTER, storeOp("D3-5", Wire.MAIN)) }
        val sideEntered = future { side().call(Wire.ENTER, storeOp("D3-5", Wire.SIDE)) }
        val enteredMain = mainEntered.get(30, TimeUnit.SECONDS)
        val enteredSide = sideEntered.get(30, TimeUnit.SECONDS)
        assertWriterPair(enteredMain, enteredSide)
        val mainDone = future { main().call(Wire.PROCEED, bundleOf("cell" to "D3-5")) }
        val sideDone = future { side().call(Wire.PROCEED, bundleOf("cell" to "D3-5")) }
        val doneMain = mainDone.get(60, TimeUnit.SECONDS)
        val doneSide = sideDone.get(60, TimeUnit.SECONDS)
        assertOkCommitted(doneMain)
        assertOkCommitted(doneSide)
        assertOverlap(enteredMain, doneMain, enteredSide, doneSide)
        val expected = laterPayload(doneMain, doneSide)
        val read = side().call(Wire.READ_STORE, bundleOf("cell" to "D3-5"))
        assertEquals(expected, read.getString("diskValue"))
        assertFalse((read.getString("diskValue") ?: "").contains(Wire.MAIN) && expected != Wire.MAIN)
        assertFalse((read.getString("diskValue") ?: "").contains(Wire.SIDE) && expected != Wire.SIDE)
        assertEquals(Wire.ALIAS, read.getString("keyAlias"))
        assertTrue(read.getBoolean("aliasPresent"))
        assertStillOriginalPids()
    }

    @Test
    fun d3_6_secureStoreReadDuringWrite() {
        main().call(Wire.RESET, resetStore(cell = "D3-6", value = Wire.OLD))
        val held = main().call(
            Wire.HOLD,
            bundleOf(
                "cell" to "D3-6",
                "target" to "store",
                "storeValue" to Wire.MAIN,
            ),
        )
        assertEquals("HELD", held.getString("phase"))
        val during = side().call(Wire.READ_STORE, bundleOf("cell" to "D3-6"))
        assertEquals(Wire.OLD, during.getString("diskValue"))
        assertNotEquals(Wire.MAIN, during.getString("diskValue"))
        assertFalse((during.getString("diskValue") ?: "").contains("PARTIAL"))
        assertTrue(during.getLong("elapsedRealtimeNanos") > held.getLong("elapsedRealtimeNanos"))
        pingBoth()
        val released = main().call(Wire.RELEASE, bundleOf("cell" to "D3-6"))
        assertOkCommitted(released)
        assertTrue(during.getLong("elapsedRealtimeNanos") < released.getLong("elapsedRealtimeNanos"))
        val after = side().call(Wire.READ_STORE, bundleOf("cell" to "D3-6"))
        assertEquals(Wire.MAIN, after.getString("diskValue"))
        assertTrue(after.getBoolean("aliasPresent"))
        assertStillOriginalPids()
    }

    @Test
    fun d3_7_faultDoesNotClaimSuccess() {
        main().call(Wire.RESET, resetStore(cell = "D3-7", value = Wire.OLD).apply { putInt("rowId", 0) })
        val mainEntered = future {
            main().call(
                Wire.ENTER,
                bundleOf(
                    "cell" to "D3-7",
                    "after" to "success",
                    "rowId" to 702,
                    "left" to Wire.MAIN,
                    "right" to Wire.MAIN,
                    "storeValue" to Wire.MAIN,
                ),
            )
        }
        val sideEntered = future {
            side().call(Wire.ENTER, bundleOf("cell" to "D3-7", "after" to "both_fault"))
        }
        val enteredMain = mainEntered.get(30, TimeUnit.SECONDS)
        val enteredSide = sideEntered.get(30, TimeUnit.SECONDS)
        assertWriterPair(enteredMain, enteredSide)
        val mainDone = future { main().call(Wire.PROCEED, bundleOf("cell" to "D3-7")) }
        val sideDone = future { side().call(Wire.PROCEED, bundleOf("cell" to "D3-7")) }
        val doneMain = mainDone.get(60, TimeUnit.SECONDS)
        val doneSide = sideDone.get(60, TimeUnit.SECONDS)
        assertOkCommitted(doneMain)
        assertEquals("error", doneSide.getString("status"))
        assertNotEquals("ok", doneSide.getString("status"))
        assertFalse(doneSide.getBoolean("committed"))
        val faultPayload = doneSide.getString("payload") ?: ""
        assertTrue("sqlite fault missing: $faultPayload", faultPayload.contains("SQLite"))
        assertTrue("store fault missing: $faultPayload", faultPayload.contains("D3InjectedFaultException"))
        assertOverlap(enteredMain, doneMain, enteredSide, doneSide)

        val rows = main().call(Wire.READ_ROWS, bundleOf("cell" to "D3-7")).getString("rows") ?: ""
        assertExact(row(rows, 702), Wire.MAIN)
        assertFalse(rows.contains("id=701"))
        assertFalse(rows.contains(Wire.FAULT))
        val disk = side().call(Wire.READ_STORE, bundleOf("cell" to "D3-7")).getString("diskValue")
        assertEquals(Wire.MAIN, disk)
        assertFalse((disk ?: "").contains(Wire.FAULT))
        assertStillOriginalPids()
    }
}

private const val PACKAGE_MAIN = "com.example.muse_app.d3.D3MainWriterService"

private fun future(block: () -> Bundle): CompletableFuture<Bundle> =
    CompletableFuture.supplyAsync(block)

private fun resetRow(cell: String, id: Int, left: String, right: String): Bundle =
    bundleOf(
        "cell" to cell,
        "rowId" to id,
        "left" to left,
        "right" to right,
    )

private fun resetStore(cell: String, value: String): Bundle =
    bundleOf("cell" to cell, "rowId" to 0, "storeValue" to value)

private fun rowOp(cell: String, id: Int, left: String, right: String): Bundle =
    bundleOf(
        "cell" to cell,
        "after" to "row",
        "rowId" to id,
        "left" to left,
        "right" to right,
        "busyMs" to 8_000,
    )

private fun storeOp(cell: String, value: String): Bundle =
    bundleOf("cell" to cell, "after" to "store", "storeValue" to value)

private fun bundleOf(vararg pairs: Pair<String, Any?>): Bundle {
    val bundle = Bundle()
    for ((key, value) in pairs) {
        when (value) {
            null -> Unit
            is String -> bundle.putString(key, value)
            is Int -> bundle.putInt(key, value)
            is Boolean -> bundle.putBoolean(key, value)
            is Long -> bundle.putLong(key, value)
            else -> error("unsupported extra $key")
        }
    }
    return bundle
}

private fun assertWriterPair(main: Bundle, side: Bundle) {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val appUid = instrumentation.targetContext.applicationInfo.uid
    val testPackageUid = instrumentation.context.applicationInfo.uid
    assertTrue(main.getInt("pid") > 0)
    assertTrue(side.getInt("pid") > 0)
    assertNotEquals(main.getInt("pid"), side.getInt("pid"))
    assertEquals(appUid, main.getInt("uid"))
    assertEquals(appUid, side.getInt("uid"))
    assertNotEquals(testPackageUid, appUid)
    assertEquals(Wire.PACKAGE, main.getString("process"))
    assertEquals("${Wire.PACKAGE}:d3", side.getString("process"))
    assertTrue((main.getString("dbPath") ?: "").endsWith("/app_flutter/muse.db"))
    assertEquals(main.getString("dbPath"), side.getString("dbPath"))
    assertEquals("FlutterSecureStorage", main.getString("prefsName"))
    assertEquals(Wire.ALIAS, main.getString("keyAlias"))
    assertEquals(Wire.ALIAS, side.getString("keyAlias"))
    assertEquals("main", main.getString("role"))
    assertEquals("side", side.getString("role"))
}

private fun assertOkCommitted(bundle: Bundle) {
    assertEquals(bundle.getString("errorMessage"), "ok", bundle.getString("status"))
    assertTrue(bundle.getBoolean("committed"))
    assertTrue(bundle.getLong("committedAt") > 0L)
}

private fun assertOverlap(enteredA: Bundle, doneA: Bundle, enteredB: Bundle, doneB: Bundle) {
    val a0 = enteredA.getLong("elapsedRealtimeNanos")
    val a1 = doneA.getLong("elapsedRealtimeNanos")
    val b0 = enteredB.getLong("elapsedRealtimeNanos")
    val b1 = doneB.getLong("elapsedRealtimeNanos")
    assertTrue("no overlap a=$a0..$a1 b=$b0..$b1", a0 < b1 && b0 < a1)
}

private fun laterPayload(first: Bundle, second: Bundle): String {
    val firstAt = first.getLong("committedAt")
    val secondAt = second.getLong("committedAt")
    assertTrue("commit timestamps tied at $firstAt", firstAt != secondAt)
    return if (firstAt > secondAt) {
        first.getString("payload") ?: ""
    } else {
        second.getString("payload") ?: ""
    }
}

private fun row(rows: String, id: Int): Pair<String, String> {
    val line = rows.lineSequence().firstOrNull { it.startsWith("id=$id ") }
        ?: error("missing id=$id in [$rows]")
    val left = Regex("""left=(\S+)""").find(line)?.groupValues?.get(1) ?: error(line)
    val right = Regex("""right=(\S+)""").find(line)?.groupValues?.get(1) ?: error(line)
    return left to right
}

private fun assertExact(pair: Pair<String, String>, expected: String) {
    assertEquals(expected, pair.first)
    assertEquals(pair.first, pair.second)
}

private fun assertBusy(bundle: Bundle) {
    assertEquals("error", bundle.getString("status"))
    assertFalse(bundle.getBoolean("committed"))
    val code = bundle.getInt("errorCode")
    val name = bundle.getString("errorName") ?: ""
    val message = bundle.getString("errorMessage") ?: ""
    val busy = code == 5 ||
        name.contains("Locked") ||
        message.contains("locked", ignoreCase = true) ||
        message.contains("busy", ignoreCase = true)
    assertTrue("expected busy, code=$code name=$name message=$message", busy)
}

private class WriterClient(
    private val context: Context,
    private val className: String,
) {
    private val thread = HandlerThread("d3-reply").apply { start() }
    private val pending = ConcurrentHashMap<Int, CompletableFuture<Bundle>>()
    private val ids = AtomicInteger()
    private val replies = Messenger(
        Handler(thread.looper) { message ->
            pending.remove(message.arg1)?.complete(message.data ?: Bundle())
            true
        },
    )
    private val connected = java.util.concurrent.CountDownLatch(1)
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
        val intent = Intent().setClassName(Wire.PACKAGE, className)
        val bound = context.bindService(intent, connection, Context.BIND_AUTO_CREATE or Context.BIND_IMPORTANT)
        assertTrue("bind failed for $className", bound)
        assertTrue("bind timed out for $className", connected.await(30, TimeUnit.SECONDS))
    }

    fun call(what: Int, extras: Bundle, timeoutMs: Long = 90_000): Bundle {
        val id = ids.incrementAndGet()
        val future = CompletableFuture<Bundle>()
        pending[id] = future
        val message = Message.obtain()
        message.what = what
        message.arg1 = id
        message.replyTo = replies
        message.data = Bundle(extras)
        val target = remote ?: error("not connected: $className")
        target.send(message)
        return try {
            future.get(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (error: Exception) {
            pending.remove(id)
            throw AssertionError("call $what to $className failed: ${error.javaClass.simpleName}", error)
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
