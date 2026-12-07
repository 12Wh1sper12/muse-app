package com.example.muse_app.d3

import android.content.Context
import android.content.SharedPreferences
import android.database.sqlite.SQLiteDatabase
import android.os.SystemClock
import android.util.Base64
import android.util.Xml
import com.it_nomads.fluttersecurestorage.FlutterSecureStorage
import com.it_nomads.fluttersecurestorage.ciphers.StorageCipher
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.security.KeyStore

/**
 * Opens the app UID's real muse.db and the real FlutterSecureStorage prefs.
 * The plugin's public write() uses apply(), which is not a cross-process barrier.
 * Encryption still goes through that plugin's cipher; the durable step is commit().
 */
class D3RealStore(private val context: Context) {
    val dbFile: File = File(context.getDir("flutter", Context.MODE_PRIVATE), D3Protocol.DB_FILE_NAME)
    val prefsFile: File = File(context.applicationInfo.dataDir, "shared_prefs/${D3Protocol.PREFS_NAME}.xml")
    val keyAlias: String = context.packageName + D3Protocol.KEY_ALIAS_SUFFIX

    private val db: SQLiteDatabase
    var walEnabled: Boolean
        private set
    private var transactionOpen = false

    init {
        val opened = SQLiteDatabase.openOrCreateDatabase(dbFile, null)
        walEnabled = opened.enableWriteAheadLogging()
        db = opened
    }

    private val storage = FlutterSecureStorage(context, HashMap<String, Any>())
    private var storageReady = false

    fun setBusyTimeout(ms: Int) {
        db.rawQuery("PRAGMA busy_timeout=$ms", null).use { cursor -> cursor.moveToFirst() }
    }

    fun aliasPresent(): Boolean {
        return try {
            val keyStore = KeyStore.getInstance("AndroidKeyStore")
            keyStore.load(null)
            keyStore.containsAlias(keyAlias)
        } catch (_: Exception) {
            false
        }
    }

    fun reset(seedId: Int, left: String, right: String, role: String, storeValue: String?) {
        check(!transactionOpen) { "reset during an open transaction" }
        setBusyTimeout(8_000)
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS ${D3Protocol.TABLE} (
                id INTEGER PRIMARY KEY NOT NULL,
                left_value TEXT NOT NULL,
                right_value TEXT NOT NULL,
                writer_role TEXT NOT NULL,
                updated_at_nanos INTEGER NOT NULL
            )
            """.trimIndent(),
        )
        db.beginTransactionNonExclusive()
        try {
            db.execSQL("DELETE FROM ${D3Protocol.TABLE}")
            if (seedId > 0) {
                insertUnlocked(seedId, left, right, role)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        if (storeValue != null) {
            writeStore(storeValue)
        }
    }

    fun beginRowChange(
        insert: Boolean,
        id: Int,
        left: String,
        right: String,
        role: String,
        exclusive: Boolean,
    ) {
        check(!transactionOpen) { "row transaction already open" }
        setBusyTimeout(8_000)
        if (exclusive) {
            db.beginTransaction()
        } else {
            db.beginTransactionNonExclusive()
        }
        transactionOpen = true
        try {
            if (insert) {
                insertUnlocked(id, left, right, role)
            } else {
                // Two statements on purpose: a reader must not observe a mixed pair.
                db.execSQL(
                    "UPDATE ${D3Protocol.TABLE} SET left_value=?, writer_role=? WHERE id=?",
                    arrayOf<Any>(left, role, id),
                )
                db.execSQL(
                    "UPDATE ${D3Protocol.TABLE} SET right_value=?, updated_at_nanos=? WHERE id=?",
                    arrayOf<Any>(right, SystemClock.elapsedRealtimeNanos(), id),
                )
            }
        } catch (error: Exception) {
            finishTransaction(commit = false)
            throw error
        }
    }

    fun finishTransaction(commit: Boolean) {
        if (!transactionOpen) {
            return
        }
        if (commit) {
            db.setTransactionSuccessful()
        }
        db.endTransaction()
        transactionOpen = false
    }

    fun writeRowCommitted(id: Int, left: String, right: String, role: String, busyMs: Int): Long {
        check(!transactionOpen) { "writeRow during an open transaction" }
        setBusyTimeout(busyMs)
        db.beginTransactionNonExclusive()
        try {
            val updatedAt = SystemClock.elapsedRealtimeNanos()
            db.execSQL(
                """
                UPDATE ${D3Protocol.TABLE}
                SET left_value=?, right_value=?, writer_role=?, updated_at_nanos=?
                WHERE id=?
                """.trimIndent(),
                arrayOf<Any>(left, right, role, updatedAt, id),
            )
            val changed = changedRows()
            if (changed != 1) {
                throw IllegalStateException("expected to update 1 row, updated $changed")
            }
            db.setTransactionSuccessful()
            return updatedAt
        } finally {
            db.endTransaction()
        }
    }

    fun insertCommitted(id: Int, left: String, right: String, role: String, busyMs: Int): Long {
        check(!transactionOpen) { "insert during an open transaction" }
        ensureHarnessTable()
        setBusyTimeout(busyMs)
        db.beginTransactionNonExclusive()
        try {
            val updatedAt = insertUnlocked(id, left, right, role)
            db.setTransactionSuccessful()
            return updatedAt
        } finally {
            db.endTransaction()
        }
    }

    fun readJournal(): String {
        setBusyTimeout(3_000)
        val out = StringBuilder()
        try {
            db.rawQuery(
                "SELECT id, state, length(resources) FROM backup_restore_operations ORDER BY created_at",
                null,
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    out.append("id=").append(cursor.getString(0))
                    out.append(" state=").append(cursor.getString(1))
                    out.append(" resourcesChars=").append(cursor.getLong(2))
                    out.append('\n')
                }
            }
        } catch (error: Exception) {
            out.append("journal_error=").append(error.javaClass.simpleName)
            out.append(' ').append(error.message ?: "")
            out.append('\n')
        }
        for (table in listOf("cards", "conversations", "messages", "memories", "worldbooks", "scenarios")) {
            try {
                db.rawQuery("SELECT COUNT(*) FROM $table", null).use { cursor ->
                    cursor.moveToFirst()
                    out.append("count_").append(table).append('=').append(cursor.getInt(0)).append('\n')
                }
            } catch (error: Exception) {
                out.append("count_").append(table).append("=ERR\n")
            }
        }
        try {
            db.rawQuery("SELECT COUNT(*) FROM scenarios WHERE name=?", arrayOf("WalkNovel")).use { cursor ->
                cursor.moveToFirst()
                out.append("walknovel=").append(cursor.getInt(0)).append('\n')
            }
        } catch (error: Exception) {
            out.append("walknovel=ERR\n")
        }
        out.append("integrity=").append(integrity()).append('\n')
        return out.toString()
    }

    private fun ensureHarnessTable() {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS ${D3Protocol.TABLE} (
                id INTEGER PRIMARY KEY NOT NULL,
                left_value TEXT NOT NULL,
                right_value TEXT NOT NULL,
                writer_role TEXT NOT NULL,
                updated_at_nanos INTEGER NOT NULL
            )
            """.trimIndent(),
        )
    }

    fun readRows(): String {
        ensureHarnessTable()
        val lines = StringBuilder()
        db.rawQuery(
            """
            SELECT id, left_value, right_value, writer_role, updated_at_nanos
            FROM ${D3Protocol.TABLE}
            ORDER BY id
            """.trimIndent(),
            null,
        ).use { cursor ->
            while (cursor.moveToNext()) {
                lines.append("id=").append(cursor.getInt(0))
                lines.append(" left=").append(cursor.getString(1))
                lines.append(" right=").append(cursor.getString(2))
                lines.append(" role=").append(cursor.getString(3))
                lines.append(" at=").append(cursor.getLong(4))
                lines.append('\n')
            }
        }
        return lines.toString()
    }

    fun integrity(): String {
        val parts = ArrayList<String>()
        db.rawQuery("PRAGMA integrity_check", null).use { cursor ->
            while (cursor.moveToNext()) {
                parts.add(cursor.getString(0))
            }
        }
        return parts.joinToString(",")
    }

    fun faultSqlite() {
        check(!transactionOpen) { "fault during an open transaction" }
        setBusyTimeout(8_000)
        db.beginTransactionNonExclusive()
        var failed: Exception? = null
        try {
            insertUnlocked(
                701,
                D3Protocol.SENTINEL_FAULT,
                D3Protocol.SENTINEL_FAULT,
                "fault",
            )
            insertUnlocked(
                701,
                D3Protocol.SENTINEL_FAULT,
                D3Protocol.SENTINEL_FAULT,
                "fault",
            )
            failed = IllegalStateException("primary key constraint did not fire")
        } catch (error: Exception) {
            failed = error
        } finally {
            db.endTransaction()
        }
        throw failed ?: IllegalStateException("sqlite fault produced no error")
    }

    private var pendingStore: String? = null

    fun beginStoreHold(value: String) {
        ensureStorage()
        val cipher = cipher()
        pendingStore = Base64.encodeToString(cipher.encrypt(value.toByteArray(Charsets.UTF_8)), 0)
    }

    fun commitPendingStore(): Long {
        val encoded = pendingStore ?: throw IllegalStateException("no pending secure-store value")
        ensureStorage()
        val prefs = preferences()
        val committed = prefs.edit().putString(prefixedStoreKey(), encoded).commit()
        pendingStore = null
        if (!committed) {
            throw IllegalStateException("SharedPreferences.commit returned false")
        }
        return SystemClock.elapsedRealtimeNanos()
    }

    fun discardPendingStore() {
        pendingStore = null
    }

    fun writeStore(value: String): Long {
        ensureStorage()
        val encoded = Base64.encodeToString(
            cipher().encrypt(value.toByteArray(Charsets.UTF_8)),
            0,
        )
        val committed = preferences().edit().putString(prefixedStoreKey(), encoded).commit()
        if (!committed) {
            throw IllegalStateException("SharedPreferences.commit returned false")
        }
        return SystemClock.elapsedRealtimeNanos()
    }

    fun faultStore() {
        ensureStorage()
        val cipher = cipher()
        val editor = preferences().edit()
        val encoded = Base64.encodeToString(
            cipher.encrypt(D3Protocol.SENTINEL_FAULT.toByteArray(Charsets.UTF_8)),
            0,
        )
        editor.putString(prefixedStoreKey(), encoded)
        try {
            cipher.decrypt(byteArrayOf(0x01, 0x02, 0x03, 0x04))
            throw D3InjectedFaultException("garbage decrypt did not throw; commit withheld")
        } catch (injected: D3InjectedFaultException) {
            throw injected
        } catch (error: Exception) {
            throw D3InjectedFaultException(
                "cipher rejected partial payload: ${error.javaClass.simpleName}",
            )
        }
    }

    fun readStoreDisk(): String? {
        ensureStorage()
        val raw = readXmlString(prefsFile, prefixedStoreKey()) ?: return null
        val plain = cipher().decrypt(Base64.decode(raw, 0))
        return String(plain, Charsets.UTF_8)
    }

    fun readStorePlugin(): String? {
        ensureStorage()
        val key = prefixedStoreKey()
        if (!storage.containsKey(key)) {
            return null
        }
        return storage.read(key)
    }

    private fun changedRows(): Int {
        db.rawQuery("SELECT changes()", null).use { cursor ->
            cursor.moveToFirst()
            return cursor.getInt(0)
        }
    }

    private fun insertUnlocked(id: Int, left: String, right: String, role: String): Long {
        val updatedAt = SystemClock.elapsedRealtimeNanos()
        db.execSQL(
            """
            INSERT INTO ${D3Protocol.TABLE}
                (id, left_value, right_value, writer_role, updated_at_nanos)
            VALUES (?,?,?,?,?)
            """.trimIndent(),
            arrayOf<Any>(id, left, right, role, updatedAt),
        )
        return updatedAt
    }

    private fun ensureStorage() {
        if (storageReady) {
            return
        }
        storage.containsKey(prefixedStoreKey())
        if (cipherOrNull() == null) {
            throw IllegalStateException("FlutterSecureStorage cipher was not initialized")
        }
        storageReady = true
    }

    private fun prefixedStoreKey(): String = storage.addPrefixToKey(D3Protocol.STORE_KEY)

    private fun cipher(): StorageCipher {
        return cipherOrNull() ?: throw IllegalStateException("storageCipher is null")
    }

    private fun cipherOrNull(): StorageCipher? {
        val field = FlutterSecureStorage::class.java.getDeclaredField("storageCipher")
        field.isAccessible = true
        return field.get(storage) as? StorageCipher
    }

    private fun preferences(): SharedPreferences {
        val field = FlutterSecureStorage::class.java.getDeclaredField("preferences")
        field.isAccessible = true
        return field.get(storage) as? SharedPreferences
            ?: throw IllegalStateException("FlutterSecureStorage preferences are null")
    }

    private fun readXmlString(file: File, name: String): String? {
        if (!file.exists()) {
            return null
        }
        val parser = Xml.newPullParser()
        file.inputStream().use { input ->
            parser.setInput(input, "UTF-8")
            var event = parser.eventType
            while (event != XmlPullParser.END_DOCUMENT) {
                if (event == XmlPullParser.START_TAG && parser.name == "string" &&
                    parser.getAttributeValue(null, "name") == name
                ) {
                    return parser.nextText()
                }
                event = parser.next()
            }
        }
        return null
    }
}

class D3InjectedFaultException(message: String) : Exception(message)
