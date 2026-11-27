package de.sonawane.transformation

import android.graphics.BitmapFactory
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.LuminanceSource
import com.google.zxing.MultiFormatReader
import com.google.zxing.NotFoundException
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.GenericMultipleBarcodeReader
import java.io.File

internal object FoodBarcode {
    private val hints = mapOf(
        DecodeHintType.POSSIBLE_FORMATS to listOf(
            BarcodeFormat.EAN_8, BarcodeFormat.EAN_13, BarcodeFormat.UPC_A, BarcodeFormat.ITF
        ),
        DecodeHintType.TRY_HARDER to true
    )

    fun read(file: File): List<String> {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        require(options.outHeight > 0 && options.outWidth > 0)
        var sample = 1
        while (maxOf(options.outHeight, options.outWidth) / sample > 2300) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        val bitmap = BitmapFactory.decodeFile(file.path, options) ?: return emptyList()
        val source = try {
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            RGBLuminanceSource(bitmap.width, bitmap.height, pixels)
        } finally {
            bitmap.recycle()
        }
        val codes = decode(source)
        return if (codes.isEmpty() && source.isRotateSupported) {
            decode(source.rotateCounterClockwise())
        } else {
            codes
        }
    }

    private fun decode(source: LuminanceSource): List<String> {
        return try {
            val reader = GenericMultipleBarcodeReader(MultiFormatReader())
            reader.decodeMultiple(BinaryBitmap(HybridBinarizer(source)), hints).map { it.text }.distinct()
        } catch (_: NotFoundException) {
            emptyList()
        }
    }
}
