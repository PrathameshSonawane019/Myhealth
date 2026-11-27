package de.sonawane.transformation

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.os.Build
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.roundToInt

internal object FoodPhotoCrop {
    fun prepare(file: File, area: List<Number>): ByteArray {
        val ratios = area.map(Number::toDouble)
        require(ratios.size == 4 && ratios.all { it.isFinite() && it in 0.0..1.0 })
        val (left, top, right, bottom) = ratios
        require(right - left >= 0.06 && bottom - top >= 0.06)
        val decoded = decode(file)
        try {
            val x = (left * decoded.width).roundToInt().coerceIn(0, decoded.width - 1)
            val y = (top * decoded.height).roundToInt().coerceIn(0, decoded.height - 1)
            val width = (right * decoded.width).roundToInt().coerceIn(x + 1, decoded.width) - x
            val height = (bottom * decoded.height).roundToInt().coerceIn(y + 1, decoded.height) - y
            val cut = Bitmap.createBitmap(decoded, x, y, width, height)
            try {
                val factor = minOf(1.0, 1440.0 / maxOf(width, height))
                val output = Bitmap.createScaledBitmap(
                    cut, maxOf(1, (width * factor).roundToInt()), maxOf(1, (height * factor).roundToInt()), true
                )
                try {
                    for (quality in listOf(88, 76, 62)) {
                        val buffer = ByteArrayOutputStream()
                        check(output.compress(Bitmap.CompressFormat.JPEG, quality, buffer))
                        if (buffer.size() <= 650000) return buffer.toByteArray()
                    }
                    error("crop too large")
                } finally {
                    if (output !== cut) output.recycle()
                }
            } finally {
                if (cut !== decoded) cut.recycle()
            }
        } finally {
            decoded.recycle()
        }
    }

    private fun decode(file: File): Bitmap {
        if (Build.VERSION.SDK_INT >= 28) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val size = info.size
                val factor = minOf(1.0, 2640.0 / maxOf(size.width, size.height))
                decoder.setTargetSize(maxOf(1, (size.width * factor).roundToInt()), maxOf(1, (size.height * factor).roundToInt()))
            }
        }
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        require(options.outWidth > 0 && options.outHeight > 0)
        var sample = 1
        while (maxOf(options.outWidth, options.outHeight) / sample > 2640) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        return requireNotNull(BitmapFactory.decodeFile(file.path, options))
    }
}
