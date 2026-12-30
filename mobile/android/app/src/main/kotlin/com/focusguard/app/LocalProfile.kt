package com.focusguard.app

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.AtomicFile
import androidx.core.content.FileProvider
import com.focusguard.app.data.ContactVault
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

// The cropped image lives inside the encrypted record. A single atomic
// replacement commits all fields together and discards the previous image.
internal object LocalProfile {
    fun access(context: Context, call: MethodCall): String? {
        val user = UUID.fromString(call.argument<String>("id")).toString()
        val file = AtomicFile(File(context.noBackupFilesDir, "display/$user"))
        val value = call.argument<String>("data")
        if (value == null) {
            if (!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists()) return null
            return ContactVault.display(file.readFully().decodeToString(), false)
        }
        require(value.length <= 2000000)
        val encrypted = ContactVault.display(value, true).encodeToByteArray()
        val stream = file.startWrite()
        try {
            stream.write(encrypted)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
        check(file.readFully().contentEquals(encrypted))
        return null
    }

    fun erase(context: Context) {
        check(File(context.noBackupFilesDir, "display").deleteRecursively())
        check(File(context.cacheDir, "portrait").deleteRecursively())
    }
}

internal class ProfilePhotos(private val activity: Activity) {
    companion object { const val REQUEST = 4233 }
    private var callback: MethodChannel.Result? = null
    private val directory = File(activity.cacheDir, "portrait")
    private var capture: File? = null

    fun pick(camera: Boolean, result: MethodChannel.Result) {
        if (callback != null) return result.error("busy", "Picker already open", null)
        callback = result
        try {
            directory.mkdirs()
            directory.listFiles()?.forEach { it.delete() }
            val intent = when {
                camera -> {
                    val file = File.createTempFile("capture", ".jpg", directory)
                    capture = file
                    val uri = FileProvider.getUriForFile(activity, activity.packageName + ".portrait", file)
                    Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                        putExtra(MediaStore.EXTRA_OUTPUT, uri)
                        clipData = ClipData.newRawUri("portrait", uri)
                        addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                }
                Build.VERSION.SDK_INT >= 33 -> Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
                else -> Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*")
            }
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            capture?.delete()
            capture = null
            callback = null
            result.error("picker", "Photo source unavailable", null)
        }
    }

    fun complete(code: Int, data: Intent?) {
        val result = callback ?: run {
            directory.listFiles()?.forEach { it.delete() }
            return
        }
        val file = capture
        capture = null
        if (code != Activity.RESULT_OK) {
            file?.delete()
            callback = null
            return result.success(null)
        }
        Thread {
            val output = runCatching { decode(file, data?.data) }
            file?.delete()
            activity.runOnUiThread {
                callback = null
                output.fold({ result.success(it) }, { result.error("photo", "Unreadable photo", null) })
            }
        }.start()
    }

    private fun decode(file: File?, uri: Uri?): Map<String, Any> {
        val input = file?.inputStream() ?: run {
            require(uri != null && uri.scheme == "content")
            requireNotNull(activity.contentResolver.openInputStream(uri))
        }
        // Decode a stable, bounded private copy even for remote document providers.
        val source = file ?: File.createTempFile("source", ".img", directory)
        try {
            input.use {
                if (file == null) source.outputStream().use { out ->
                    val block = ByteArray(65536)
                    var count = 0
                    while (true) {
                        val n = it.read(block)
                        if (n < 0) break
                        count += n
                        require(count <= 32 * 1024 * 1024)
                        out.write(block, 0, n)
                    }
                }
            }
            require(source.length() in 1L..33554432L)
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true; inSampleSize = 1 }
            BitmapFactory.decodeFile(source.path, options)
            require(options.outWidth in 1..65536 && options.outHeight in 1..65536)
            while (maxOf(options.outWidth, options.outHeight) > 1536 * options.inSampleSize)
                options.inSampleSize *= 2
            options.inJustDecodeBounds = false
            val orientation = runCatching {
                ExifInterface(source.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
            }.getOrDefault(1)
            val bitmap = requireNotNull(BitmapFactory.decodeFile(source.path, options))
            val matrix = Matrix().apply {
                when (orientation) {
                    3, 4 -> setRotate(180f)
                    5, 6 -> setRotate(90f)
                    7, 8 -> setRotate(-90f)
                }
                if (orientation in listOf(2, 4, 5, 7)) postScale(-1f, 1f)
            }
            val image = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            val bytes = ByteArrayOutputStream()
            check(image.compress(Bitmap.CompressFormat.JPEG, 90, bytes))
            return mapOf("bytes" to bytes.toByteArray(), "width" to image.width, "height" to image.height)
        } finally {
            if (file == null) source.delete()
        }
    }
}
