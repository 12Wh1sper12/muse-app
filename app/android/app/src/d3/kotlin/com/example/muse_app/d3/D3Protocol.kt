package com.example.muse_app.d3

// Integer contract shared with the androidTest copy. The test process cannot
// load these classes from the app APK, so the numbers are duplicated there.
object D3Protocol {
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
    const val FAULT = 12
    const val READ_JOURNAL = 13

    const val PREFS_NAME = "FlutterSecureStorage"
    const val KEY_ALIAS_SUFFIX = ".FlutterSecureStoragePluginKey"
    const val DB_FILE_NAME = "muse.db"
    const val TABLE = "d3_harness_row"
    const val STORE_KEY = "d3_harness_sentinel"

    const val SENTINEL_OLD = "D3_SENTINEL_OLD_COMPLETE"
    const val SENTINEL_MAIN = "D3_SENTINEL_MAIN_COMPLETE"
    const val SENTINEL_SIDE = "D3_SENTINEL_SIDE_COMPLETE"
    const val SENTINEL_FAULT = "D3_SENTINEL_FAULT_PARTIAL"

    const val OP_UPDATE = "update"
    const val OP_INSERT = "insert"
    const val OP_STORE = "store"
    const val OP_ROW = "row"
    const val OP_SQLITE_FAULT = "sqlite"
    const val OP_STORE_FAULT = "store_fault"
    const val OP_SUCCESS = "success"
    const val OP_BOTH_FAULT = "both_fault"
}
