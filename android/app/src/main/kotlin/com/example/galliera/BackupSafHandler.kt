package com.example.galliera

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Channel `galliera/backup_saf`: ekspor & pulihkan cadangan kurasi JSON lewat
 * Storage Access Framework (SAF, tanpa `MANAGE_EXTERNAL_STORAGE`), serta kueri
 * cepat fingerprint MediaStore untuk pencocokan item saat restore.
 */
class BackupSafHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    private var pendingPickTree: MethodChannel.Result? = null
    private var pendingPickFile: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFolder" -> pickFolder(result)
            "hasFolderAccess" -> {
                val uriStr = call.argument<String>("uri")
                if (uriStr.isNullOrEmpty()) {
                    result.success(false)
                    return
                }
                io.execute {
                    val ok = runCatching { hasFolderAccess(uriStr) }.getOrDefault(false)
                    main.post { result.success(ok) }
                }
            }
            "writeBackup" -> {
                val treeUri = call.argument<String>("treeUri")
                val fileName = call.argument<String>("fileName")
                val content = call.argument<String>("content")
                val maxVersions = (call.argument<Number>("maxVersions")?.toInt() ?: 3).coerceAtLeast(1)
                if (treeUri.isNullOrEmpty() || fileName.isNullOrEmpty() || content == null) {
                    result.error("bad_args", "treeUri/fileName/content kosong", null)
                    return
                }
                io.execute {
                    val res = writeBackup(treeUri, fileName, content, maxVersions)
                    main.post { result.success(res) }
                }
            }
            "pickAndReadBackup" -> pickAndReadBackup(result)
            "queryMediaFingerprints" -> {
                @Suppress("UNCHECKED_CAST")
                val ids = call.argument<List<String>>("ids")
                io.execute {
                    val data = runCatching {
                        if (ids != null) queryFingerprintsByIds(ids) else queryAllFingerprints()
                    }.onFailure { Log.w(TAG, "queryMediaFingerprints gagal", it) }.getOrNull()
                    main.post {
                        if (data == null) {
                            result.error("query_failed", "Gagal membaca MediaStore", null)
                        } else {
                            result.success(data)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    // -------------------------------------------------------------------------
    // SAF: Pilih folder & tulis JSON (maks 3 versi)
    // -------------------------------------------------------------------------

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPickTree != null) {
            result.error("busy", "Pemilih folder sedang terbuka", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
        pendingPickTree = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_TREE)
        } catch (e: Exception) {
            pendingPickTree = null
            result.error("launch_failed", e.message, null)
        }
    }

    private fun hasFolderAccess(treeUriStr: String): Boolean {
        val treeUri = Uri.parse(treeUriStr)
        val persisted = cr.persistedUriPermissions.any {
            it.uri == treeUri && it.isReadPermission && it.isWritePermission
        }
        if (!persisted) return false
        val docId = DocumentsContract.getTreeDocumentId(treeUri)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        return cr.query(
            docUri,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
            null,
            null,
            null,
        )?.use { it.moveToFirst() } ?: false
    }

    private fun writeBackup(
        treeUriStr: String,
        fileName: String,
        content: String,
        maxVersions: Int,
    ): Map<String, Any?> {
        return try {
            val treeUri = Uri.parse(treeUriStr)
            val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
            val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)

            val createdUri = DocumentsContract.createDocument(
                cr,
                parentDocUri,
                "application/json",
                fileName,
            ) ?: return mapOf("ok" to false, "error" to "Tidak bisa membuat file di folder cadangan")

            cr.openOutputStream(createdUri, "wt")?.use { out ->
                out.write(content.toByteArray(Charsets.UTF_8))
                out.flush()
            } ?: return mapOf("ok" to false, "error" to "Tidak bisa membuka aliran tulis file")

            val actualName = queryDisplayName(createdUri) ?: fileName
            val kept = pruneOldBackups(treeUri, treeDocId, maxVersions)
            mapOf(
                "ok" to true,
                "fileName" to actualName,
                "kept" to kept,
            )
        } catch (e: SecurityException) {
            Log.w(TAG, "izin folder SAF hilang", e)
            mapOf("ok" to false, "error" to "permission_lost")
        } catch (e: Exception) {
            Log.w(TAG, "tulis cadangan SAF gagal", e)
            mapOf("ok" to false, "error" to (e.message ?: e.javaClass.simpleName))
        }
    }

    private data class BackupFileEntry(
        val docId: String,
        val name: String,
        val lastModified: Long,
    )

    private fun pruneOldBackups(treeUri: Uri, treeDocId: String, maxVersions: Int): Int {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        val entries = mutableListOf<BackupFileEntry>()
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        runCatching {
            cr.query(childrenUri, projection, null, null, null)?.use { c ->
                val idIdx = c.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = c.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val modIdx = c.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                while (c.moveToNext()) {
                    val docId = if (idIdx >= 0) c.getString(idIdx) else continue
                    val name = if (nameIdx >= 0) c.getString(nameIdx) else continue
                    if (docId == null || name == null) continue
                    if (!name.startsWith(BACKUP_PREFIX) || !name.endsWith(BACKUP_SUFFIX)) continue
                    val mod = if (modIdx >= 0) c.getLong(modIdx) else 0L
                    entries.add(BackupFileEntry(docId, name, mod))
                }
            }
        }
        entries.sortWith(
            compareByDescending<BackupFileEntry> { it.lastModified }
                .thenByDescending { it.name },
        )
        if (entries.size > maxVersions) {
            for (old in entries.drop(maxVersions)) {
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, old.docId)
                runCatching { DocumentsContract.deleteDocument(cr, docUri) }
                    .onFailure { Log.w(TAG, "hapus cadangan lama gagal: ${old.name}", it) }
            }
        }
        return entries.size.coerceAtMost(maxVersions)
    }

    // -------------------------------------------------------------------------
    // SAF: Pilih & baca file JSON
    // -------------------------------------------------------------------------

    private fun pickAndReadBackup(result: MethodChannel.Result) {
        if (pendingPickFile != null) {
            result.error("busy", "Pemilih file sedang terbuka", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/json", "text/plain", "application/octet-stream"),
            )
        }
        pendingPickFile = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_FILE)
        } catch (e: Exception) {
            pendingPickFile = null
            result.error("launch_failed", e.message, null)
        }
    }

    private fun readTextFromUri(uri: Uri): Map<String, Any?> {
        val name = queryDisplayName(uri) ?: "cadangan.json"
        cr.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                total += read
                if (total > MAX_READ_BYTES) {
                    throw IllegalArgumentException("Ukuran file terlalu besar")
                }
                out.write(buf, 0, read)
            }
            return mapOf(
                "name" to name,
                "content" to out.toString(Charsets.UTF_8.name()),
            )
        } ?: throw IllegalStateException("File tidak bisa dibuka")
    }

    // -------------------------------------------------------------------------
    // Activity Result
    // -------------------------------------------------------------------------

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return when (requestCode) {
            REQUEST_PICK_TREE -> {
                val pending = pendingPickTree ?: return false
                pendingPickTree = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null) {
                    pending.success(null)
                    return true
                }
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                runCatching { cr.takePersistableUriPermission(uri, flags) }
                    .onFailure {
                        val granted = (data?.flags ?: 0) and flags
                        if (granted != 0) {
                            runCatching { cr.takePersistableUriPermission(uri, granted) }
                        }
                    }
                val displayName = friendlyFolderName(uri)
                pending.success(mapOf("uri" to uri.toString(), "displayName" to displayName))
                true
            }
            REQUEST_PICK_FILE -> {
                val pending = pendingPickFile ?: return false
                pendingPickFile = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null) {
                    pending.success(null)
                    return true
                }
                io.execute {
                    try {
                        val payload = readTextFromUri(uri)
                        main.post { pending.success(payload) }
                    } catch (e: Exception) {
                        Log.w(TAG, "baca file cadangan gagal", e)
                        main.post { pending.error("read_failed", e.message, null) }
                    }
                }
                true
            }
            else -> false
        }
    }

    // -------------------------------------------------------------------------
    // MediaStore Fingerprint Query (cepat, satu pass per jenis media)
    // -------------------------------------------------------------------------

    private fun queryFingerprintsByIds(ids: List<String>): Map<String, Map<String, Any?>> {
        val numericIds = ids.mapNotNull { it.toLongOrNull() }.distinct()
        if (numericIds.isEmpty()) return emptyMap()
        val result = HashMap<String, Map<String, Any?>>(numericIds.size)
        val collections = listOf(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
        )
        for (collection in collections) {
            for (chunk in numericIds.chunked(400)) {
                val placeholders = chunk.joinToString(",") { "?" }
                val selection = "${MediaStore.MediaColumns._ID} IN ($placeholders)"
                val args = chunk.map { it.toString() }.toTypedArray()
                queryCollection(collection, selection, args) { id, map ->
                    result[id] = map
                }
            }
        }
        return result
    }

    private fun queryAllFingerprints(): List<Map<String, Any?>> {
        val list = ArrayList<Map<String, Any?>>(256)
        val collections = listOf(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
        )
        for (collection in collections) {
            queryCollection(collection, null, null) { id, map ->
                val item = HashMap<String, Any?>(5)
                item["id"] = id
                item.putAll(map)
                list.add(item)
            }
        }
        return list
    }

    private fun queryCollection(
        collection: Uri,
        selection: String?,
        selectionArgs: Array<String>?,
        onRow: (String, Map<String, Any?>) -> Unit,
    ) {
        val useRelPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val pathCol = if (useRelPath) {
            MediaStore.MediaColumns.RELATIVE_PATH
        } else {
            @Suppress("DEPRECATION")
            MediaStore.MediaColumns.DATA
        }
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.MediaColumns.DATE_ADDED,
            pathCol,
        )
        val extRoot = if (!useRelPath) {
            @Suppress("DEPRECATION")
            Environment.getExternalStorageDirectory().path.trimEnd('/') + "/"
        } else {
            ""
        }
        cr.query(collection, projection, selection, selectionArgs, null)?.use { c ->
            val idIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val sizeIdx = c.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val takenIdx = c.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN)
            val addedIdx = c.getColumnIndex(MediaStore.MediaColumns.DATE_ADDED)
            val pathIdx = c.getColumnIndex(pathCol)
            while (c.moveToNext()) {
                val id = c.getLong(idIdx).toString()
                val name = c.getString(nameIdx) ?: ""
                val size = c.getLong(sizeIdx)
                val rawTaken = if (takenIdx >= 0 && !c.isNull(takenIdx)) c.getLong(takenIdx) else 0L
                val rawAdded = if (addedIdx >= 0 && !c.isNull(addedIdx)) c.getLong(addedIdx) else 0L
                val dateTaken = if (rawTaken > 0L) rawTaken else rawAdded * 1000L
                val rawPath = if (pathIdx >= 0 && !c.isNull(pathIdx)) c.getString(pathIdx) else ""
                val relPath = if (useRelPath) {
                    normalizeRelPath(rawPath)
                } else {
                    extractRelPathFromData(rawPath, extRoot)
                }
                onRow(
                    id,
                    mapOf(
                        "relPath" to relPath,
                        "name" to name,
                        "size" to size,
                        "dateTaken" to dateTaken,
                    ),
                )
            }
        }
    }

    private fun normalizeRelPath(raw: String): String {
        val clean = raw.replace('\\', '/').trim().trimStart('/')
        if (clean.isEmpty()) return ""
        return if (clean.endsWith('/')) clean else "$clean/"
    }

    private fun extractRelPathFromData(dataPath: String, extRoot: String): String {
        val normalized = dataPath.replace('\\', '/')
        val withoutRoot = if (extRoot.isNotEmpty() && normalized.startsWith(extRoot)) {
            normalized.substring(extRoot.length)
        } else {
            normalized.trimStart('/')
        }
        val lastSlash = withoutRoot.lastIndexOf('/')
        if (lastSlash < 0) return ""
        return normalizeRelPath(withoutRoot.substring(0, lastSlash + 1))
    }

    private fun queryDisplayName(uri: Uri): String? {
        return runCatching {
            cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull()
    }

    private fun friendlyFolderName(treeUri: Uri): String {
        return runCatching {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            // Contoh docId: "primary:Download/Galliera" atau "1234-5678:Backup"
            val afterColon = docId.substringAfter(':', docId).trim('/')
            if (afterColon.isNotEmpty()) afterColon else docId
        }.getOrElse { treeUri.lastPathSegment ?: "Folder cadangan" }
    }

    companion object {
        private const val TAG = "BackupSaf"
        const val REQUEST_PICK_TREE = 0x6A14
        const val REQUEST_PICK_FILE = 0x6A15
        private const val BACKUP_PREFIX = "galliera-backup-"
        private const val BACKUP_SUFFIX = ".json"
        private const val MAX_READ_BYTES = 25 * 1024 * 1024 // 25 MB
    }
}
