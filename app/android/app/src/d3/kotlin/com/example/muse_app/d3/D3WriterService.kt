package com.example.muse_app.d3

import android.app.Application
import android.app.Service
import android.content.Intent
import android.database.sqlite.SQLiteDatabaseLockedException
import android.database.sqlite.SQLiteException
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.concurrent.Executors

class D3MainWriterService : D3WriterService()

class D3SideWriterService : D3WriterService()

open class D3WriterService : Service() {
    private val worker = Executors.newSingleThreadExecutor()
    private val handlerThread = HandlerThread("d3-control")
    private val holdBarrier = Barrier()
    private val proceedBarrier = Barrier()
    private lateinit var store: D3RealStore
    private lateinit var messenger: Messenger

    @Volatile private var holdActive = false
    @Volatile private var enterActive = false
    @Volatile private var proceedCancel = false
    @Volatile private var releaseReplyTo: Messenger? = null
    @Volatile private var releaseId: Int = 0

    private val proceedLock = Object()
    private var proceedReplyTo: Messenger? = null
    private var proceedId: Int = 0
    private var proceedResult: Bundle? = null
    private var proceedDone = false

    override fun onCreate() {
        super.onCreate()
        store = D3RealStore(applicationContext)
        handlerThread.start()
        messenger = Messenger(
            Handler(handlerThread.looper) { message ->
                dispatch(message)
                true
            },
        )
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        worker.shutdownNow()
        handlerThread.quitSafely()
        super.onDestroy()
    }

    private fun dispatch(message: Message) {
        val replyTo = message.replyTo
        val requestId = message.arg1
        val what = message.what
        val extras = Bundle(message.data)
        when (what) {
            D3Protocol.PING -> reply(replyTo, requestId, identity(extras, "PING"))
            D3Protocol.RELEASE -> onRelease(replyTo, requestId, extras)
            D3Protocol.PROCEED -> onProceed(replyTo, requestId, extras)
            else -> worker.execute {
                try {
                    when (what) {
                        D3Protocol.RESET -> reply(replyTo, requestId, doReset(extras))
                        D3Protocol.ENTER -> doEnter(replyTo, requestId, extras)
                        D3Protocol.HOLD -> doHold(replyTo, requestId, extras)
                        D3Protocol.READ_ROWS -> reply(replyTo, requestId, doReadRows(extras))
                        D3Protocol.READ_STORE -> reply(replyTo, requestId, doReadStore(extras))
                        D3Protocol.INTEGRITY -> reply(replyTo, requestId, doIntegrity(extras))
                        D3Protocol.WRITE_ROW -> reply(replyTo, requestId, doWriteRow(extras))
                        D3Protocol.WRITE_STORE -> reply(replyTo, requestId, doWriteStore(extras))
                        D3Protocol.FAULT -> reply(replyTo, requestId, doFault(extras))
                        D3Protocol.READ_JOURNAL -> reply(replyTo, requestId, doReadJournal(extras))
                        else -> reply(replyTo, requestId, failure(extras, "ERROR", IllegalArgumentException("unknown command $what")))
                    }
                } catch (error: Exception) {
                    reply(replyTo, requestId, failure(extras, "ERROR", error))
                }
            }
        }
    }

    private fun doReset(extras: Bundle): Bundle {
        store.reset(
            seedId = extras.getInt("rowId"),
            left = extras.getString("left") ?: "",
            right = extras.getString("right") ?: "",
            role = role(),
            storeValue = if (extras.containsKey("storeValue")) extras.getString("storeValue") else null,
        )
        return identity(extras, "RESET").apply {
            putBoolean("committed", true)
            putLong("committedAt", SystemClock.elapsedRealtimeNanos())
        }
    }

    private fun doEnter(replyTo: Messenger?, requestId: Int, extras: Bundle) {
        enterActive = true
        proceedCancel = false
        try {
            synchronized(proceedLock) {
                proceedReplyTo = null
                proceedId = 0
                proceedResult = null
                proceedDone = false
            }
            val generation = proceedBarrier.arm()
            reply(replyTo, requestId, identity(extras, "ENTERED"))
            val released = proceedBarrier.await(generation, 90_000)
            val result = if (!released) {
                failure(extras, "ENTER", IllegalStateException("proceed barrier timed out"))
            } else if (proceedCancel) {
                identity(extras, "CANCELLED")
            } else {
                try {
                    runParked(extras)
                } catch (error: Exception) {
                    failure(extras, "DONE", error)
                }
            }
            val target: Messenger?
            val targetId: Int
            synchronized(proceedLock) {
                proceedResult = result
                proceedDone = true
                target = proceedReplyTo
                targetId = proceedId
            }
            if (target != null) {
                reply(target, targetId, result)
            }
        } finally {
            enterActive = false
        }
    }

    private fun onProceed(replyTo: Messenger?, requestId: Int, extras: Bundle) {
        if (!enterActive) {
            reply(replyTo, requestId, identity(extras, "PROCEED").apply { putString("status", "idle") })
            return
        }
        proceedCancel = extras.getBoolean("cancel")
        val ready: Bundle?
        synchronized(proceedLock) {
            proceedReplyTo = replyTo
            proceedId = requestId
            ready = if (proceedDone) proceedResult else null
        }
        proceedBarrier.release()
        if (ready != null) {
            reply(replyTo, requestId, ready)
        }
    }

    private fun runParked(extras: Bundle): Bundle {
        return when (extras.getString("after")) {
            D3Protocol.OP_ROW -> doWriteRow(extras)
            D3Protocol.OP_STORE -> doWriteStore(extras)
            D3Protocol.OP_SUCCESS -> doSuccess(extras)
            D3Protocol.OP_SQLITE_FAULT -> doFault(extras.apply { putString("target", D3Protocol.OP_SQLITE_FAULT) })
            D3Protocol.OP_STORE_FAULT -> doFault(extras.apply { putString("target", D3Protocol.OP_STORE_FAULT) })
            D3Protocol.OP_BOTH_FAULT -> doFault(extras.apply { putString("target", D3Protocol.OP_BOTH_FAULT) })
            else -> failure(extras, "DONE", IllegalArgumentException("unknown parked op"))
        }
    }

    private fun doHold(replyTo: Messenger?, requestId: Int, extras: Bundle) {
        try {
            when (extras.getString("target")) {
                D3Protocol.OP_UPDATE -> store.beginRowChange(
                    insert = false,
                    id = extras.getInt("rowId"),
                    left = extras.getString("left") ?: "",
                    right = extras.getString("right") ?: "",
                    role = role(),
                    exclusive = extras.getBoolean("exclusive"),
                )
                D3Protocol.OP_INSERT -> store.beginRowChange(
                    insert = true,
                    id = extras.getInt("rowId"),
                    left = extras.getString("left") ?: "",
                    right = extras.getString("right") ?: "",
                    role = role(),
                    exclusive = extras.getBoolean("exclusive"),
                )
                D3Protocol.OP_STORE -> store.beginStoreHold(extras.getString("storeValue") ?: "")
                else -> throw IllegalArgumentException("unknown hold target")
            }
        } catch (error: Exception) {
            reply(replyTo, requestId, failure(extras, "HOLD", error))
            return
        }
        val generation = holdBarrier.arm()
        holdActive = true
        reply(replyTo, requestId, identity(extras, "HELD"))
        val released = holdBarrier.await(generation, 90_000)
        val result = try {
            if (!released) {
                store.finishTransaction(commit = false)
                store.discardPendingStore()
                failure(extras, "RELEASED", IllegalStateException("release barrier timed out"))
            } else if (extras.getBoolean("commitOnRelease", true)) {
                if (extras.getString("target") == D3Protocol.OP_STORE) {
                    val committedAt = store.commitPendingStore()
                    identity(extras, "RELEASED").apply {
                        putBoolean("committed", true)
                        putLong("committedAt", committedAt)
                        putString("payload", extras.getString("storeValue"))
                    }
                } else {
                    store.finishTransaction(commit = true)
                    identity(extras, "RELEASED").apply {
                        putBoolean("committed", true)
                        putLong("committedAt", SystemClock.elapsedRealtimeNanos())
                        putString("payload", extras.getString("left"))
                    }
                }
            } else {
                store.finishTransaction(commit = false)
                store.discardPendingStore()
                identity(extras, "RELEASED").apply { putBoolean("committed", false) }
            }
        } catch (error: Exception) {
            try {
                store.finishTransaction(commit = false)
            } catch (_: Exception) {
            }
            store.discardPendingStore()
            failure(extras, "RELEASED", error)
        } finally {
            holdActive = false
        }
        val target = releaseReplyTo
        val targetId = releaseId
        if (target != null) {
            reply(target, targetId, result)
        }
    }

    private fun onRelease(replyTo: Messenger?, requestId: Int, extras: Bundle) {
        if (!holdActive) {
            reply(replyTo, requestId, identity(extras, "RELEASE").apply { putString("status", "idle") })
            return
        }
        releaseReplyTo = replyTo
        releaseId = requestId
        holdBarrier.release()
    }

    private fun doWriteRow(extras: Bundle): Bundle {
        val left = extras.getString("left") ?: ""
        val right = extras.getString("right") ?: ""
        val busyMs = extras.getInt("busyMs", 8_000)
        val committedAt = if (extras.getBoolean("insert")) {
            store.insertCommitted(extras.getInt("rowId"), left, right, role(), busyMs)
        } else {
            store.writeRowCommitted(extras.getInt("rowId"), left, right, role(), busyMs)
        }
        return identity(extras, "COMMITTED").apply {
            putBoolean("committed", true)
            putLong("committedAt", committedAt)
            putString("payload", left)
            putString("rows", store.readRows())
        }
    }

    private fun doWriteStore(extras: Bundle): Bundle {
        val value = extras.getString("storeValue") ?: ""
        val committedAt = store.writeStore(value)
        return identity(extras, "COMMITTED").apply {
            putBoolean("committed", true)
            putLong("committedAt", committedAt)
            putString("payload", value)
            putString("diskValue", store.readStoreDisk() ?: "")
        }
    }

    private fun doSuccess(extras: Bundle): Bundle {
        val left = extras.getString("left") ?: D3Protocol.SENTINEL_MAIN
        val right = extras.getString("right") ?: left
        val committedAt = store.insertCommitted(extras.getInt("rowId", 702), left, right, role(), 8_000)
        val storeAt = store.writeStore(extras.getString("storeValue") ?: left)
        return identity(extras, "COMMITTED").apply {
            putBoolean("committed", true)
            putLong("committedAt", maxOf(committedAt, storeAt))
            putString("payload", left)
            putString("rows", store.readRows())
            putString("diskValue", store.readStoreDisk() ?: "")
        }
    }

    private fun doFault(extras: Bundle): Bundle {
        if (extras.getString("target") == D3Protocol.OP_BOTH_FAULT) {
            val sqliteError = try {
                store.faultSqlite()
                IllegalStateException("sqlite fault returned without throwing")
            } catch (error: Exception) {
                error
            }
            val storeError = try {
                store.faultStore()
                IllegalStateException("secure-store fault returned without throwing")
            } catch (error: Exception) {
                error
            }
            return failure(extras, "FAULT", sqliteError).apply {
                putBoolean("committed", false)
                putString(
                    "payload",
                    "sqlite=${sqliteError.javaClass.simpleName} store=${storeError.javaClass.simpleName}",
                )
                putString("errorMessage", "${sqliteError.message ?: ""} | ${storeError.message ?: ""}".take(300))
                putString("rows", tryRows())
                putString("diskValue", tryDisk())
            }
        }
        try {
            when (extras.getString("target")) {
                D3Protocol.OP_STORE_FAULT -> store.faultStore()
                else -> store.faultSqlite()
            }
            return failure(extras, "FAULT", IllegalStateException("fault returned without throwing"))
        } catch (error: Exception) {
            return failure(extras, "FAULT", error).apply {
                putBoolean("committed", false)
                putString("rows", tryRows())
                putString("diskValue", tryDisk())
            }
        }
    }

    private fun tryRows(): String {
        return try {
            store.readRows()
        } catch (error: Exception) {
            "read-after-fault failed: ${error.javaClass.simpleName}"
        }
    }

    private fun doReadRows(extras: Bundle): Bundle {
        val rows = store.readRows()
        return identity(extras, "READ").apply { putString("rows", rows) }
    }

    private fun doReadJournal(extras: Bundle): Bundle {
        val journal = store.readJournal()
        return identity(extras, "READ").apply {
            putString("payload", journal)
            putString("rows", journal)
        }
    }

    private fun doReadStore(extras: Bundle): Bundle {
        val disk = store.readStoreDisk()
        val plugin = store.readStorePlugin()
        return identity(extras, "READ").apply {
            putString("diskValue", disk ?: "")
            putString("pluginValue", plugin ?: "")
            putString("payload", disk ?: "")
        }
    }

    private fun doIntegrity(extras: Bundle): Bundle {
        val report = store.integrity()
        return identity(extras, "INTEGRITY").apply { putString("payload", report) }
    }

    private fun tryDisk(): String {
        return try {
            store.readStoreDisk() ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun identity(extras: Bundle, phase: String): Bundle {
        return Bundle().apply {
            putString("cell", extras.getString("cell") ?: "")
            putInt("pid", Process.myPid())
            putInt("uid", Process.myUid())
            putString("process", processName())
            putString("role", role())
            putLong("elapsedRealtimeNanos", SystemClock.elapsedRealtimeNanos())
            putLong("wallTimeMillis", System.currentTimeMillis())
            putString("phase", phase)
            putString("status", "ok")
            putInt("errorCode", 0)
            putString("errorName", "")
            putString("errorMessage", "")
            putBoolean("committed", false)
            putLong("committedAt", 0L)
            putString("dbPath", store.dbFile.absolutePath)
            putString("prefsName", D3Protocol.PREFS_NAME)
            putString("keyAlias", store.keyAlias)
            putBoolean("aliasPresent", store.aliasPresent())
            putBoolean("walEnabled", store.walEnabled)
            putString("payload", "")
            putString("rows", "")
            putString("diskValue", "")
            putString("pluginValue", "")
        }
    }

    private fun failure(extras: Bundle, phase: String, error: Exception): Bundle {
        return identity(extras, phase).apply {
            putString("status", "error")
            putBoolean("committed", false)
            putInt("errorCode", sqliteCode(error))
            putString("errorName", error.javaClass.simpleName)
            putString("errorMessage", (error.message ?: "").take(300))
        }
    }

    private fun reply(replyTo: Messenger?, requestId: Int, payload: Bundle) {
        logBundle(payload)
        if (replyTo == null) {
            return
        }
        val outgoing = Message.obtain()
        outgoing.what = requestId
        outgoing.arg1 = requestId
        outgoing.data = payload
        replyTo.send(outgoing)
    }

    private fun role(): String = if (processName().endsWith(":d3")) "side" else "main"

    private fun processName(): String {
        if (Build.VERSION.SDK_INT >= 28) {
            return Application.getProcessName()
        }
        return File("/proc/self/cmdline").readBytes().toString(Charsets.UTF_8).trim { it <= ' ' }
    }

    private fun logBundle(payload: Bundle) {
        Log.i(
            "D3HARNESS",
            "cell=${payload.getString("cell")} phase=${payload.getString("phase")} " +
                "role=${payload.getString("role")} pid=${payload.getInt("pid")} " +
                "uid=${payload.getInt("uid")} process=${payload.getString("process")} " +
                "t=${payload.getLong("elapsedRealtimeNanos")} status=${payload.getString("status")} " +
                "errorCode=${payload.getInt("errorCode")} errorName=${payload.getString("errorName")} " +
                "errorMessage=${payload.getString("errorMessage")} " +
                "committed=${payload.getBoolean("committed")} payload=${payload.getString("payload")}",
        )
    }

    private class Barrier {
        private val lock = Object()
        private var generation = 0
        private var open = false

        fun arm(): Int = synchronized(lock) {
            generation += 1
            open = false
            generation
        }

        fun await(generation: Int, timeoutMs: Long): Boolean {
            val deadline = SystemClock.elapsedRealtime() + timeoutMs
            synchronized(lock) {
                while (!open && this.generation == generation) {
                    val remaining = deadline - SystemClock.elapsedRealtime()
                    if (remaining <= 0L) {
                        return false
                    }
                    lock.wait(remaining)
                }
                return open && this.generation == generation
            }
        }

        fun release() = synchronized(lock) {
            open = true
            lock.notifyAll()
        }
    }
}

private fun sqliteCode(error: Throwable): Int {
    val message = error.message ?: ""
    val match = Regex("""\(code (\d+)\)""").find(message)
    if (match != null) {
        return match.groupValues[1].toInt()
    }
    if (error is SQLiteDatabaseLockedException) {
        return 5
    }
    if (error is SQLiteException && message.contains("locked", ignoreCase = true)) {
        return 5
    }
    return -1
}
