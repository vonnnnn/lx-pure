package com.lxpure.music.ui.report

import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.content.FileProvider
import coil.ImageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.lxpure.music.domain.model.ListeningReport
import com.lxpure.music.domain.model.ListeningReportBuilder
import com.lxpure.music.domain.model.ListeningReportPeriod
import com.lxpure.music.domain.model.RankedTrackStat
import com.lxpure.music.domain.model.ReportPosterTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.time.LocalDate
import java.time.Year
import java.time.YearMonth
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

internal data class PosterPaletteSpec(
    val bg: Int,
    val heroCard: Int,
    val leftSlab: Int,
    val floatPillBg: Int,
    val floatPillBorder: Int,
    val cardBg: Int,
    val blueprintStroke: Int,
    val rippleColor: Int,
    val accent: Int,
    val ink: Int,
    val inkSub: Int,
    val inkMuted: Int,
    val heroText: Int,
    val heroShadow: Int,
    val vinylDisc: Int,
    val isLightCanvas: Boolean
)

internal fun posterPaletteFor(theme: ReportPosterTheme): PosterPaletteSpec = when (theme) {
    ReportPosterTheme.GLACIER -> PosterPaletteSpec(
        bg = 0xFF0B0F17.toInt(),
        heroCard = 0xFF23344C.toInt(),
        leftSlab = 0x2258789E,
        floatPillBg = 0xF511161F.toInt(),
        floatPillBorder = 0xBE2E4057.toInt(),
        cardBg = 0xE2101723.toInt(),
        blueprintStroke = 0xA658789E.toInt(),
        rippleColor = 0xFF7AA5D2.toInt(),
        accent = 0xFF7BB3E0.toInt(),
        ink = 0xFFF3EFE6.toInt(),
        inkSub = 0xFFA6B7CB.toInt(),
        inkMuted = 0xFF6F839B.toInt(),
        heroText = 0xFFF4F1EA.toInt(),
        heroShadow = 0xB00B1018.toInt(),
        vinylDisc = 0xFF182230.toInt(),
        isLightCanvas = false
    )
    ReportPosterTheme.PAPER -> PosterPaletteSpec(
        bg = 0xFFF2EFE8.toInt(),
        heroCard = 0xFF23354D.toInt(),
        leftSlab = 0x246985A5,
        floatPillBg = 0xF8FAF8F3.toInt(),
        floatPillBorder = 0xC8B8C5D4.toInt(),
        cardBg = 0xECFAF8F3.toInt(),
        blueprintStroke = 0xA86985A5.toInt(),
        rippleColor = 0xFF5E82AA.toInt(),
        accent = 0xFF2E5E8E.toInt(),
        ink = 0xFF15202E.toInt(),
        inkSub = 0xFF4E6178.toInt(),
        inkMuted = 0xFF7C8EA3.toInt(),
        heroText = 0xFFF4F1EA.toInt(),
        heroShadow = 0xA8101926.toInt(),
        vinylDisc = 0xFF1E2B3C.toInt(),
        isLightCanvas = true
    )
    ReportPosterTheme.MIST -> PosterPaletteSpec(
        bg = 0xFF121A26.toInt(),
        heroCard = 0xFF2B415E.toInt(),
        leftSlab = 0x26749BC4,
        floatPillBg = 0xF516202E.toInt(),
        floatPillBorder = 0xC03A5270.toInt(),
        cardBg = 0xE6172231.toInt(),
        blueprintStroke = 0xAA6A8EB5.toInt(),
        rippleColor = 0xFF8BB8E8.toInt(),
        accent = 0xFF8CC4F0.toInt(),
        ink = 0xFFF5F2EB.toInt(),
        inkSub = 0xFFB3C4D8.toInt(),
        inkMuted = 0xFF7D93AC.toInt(),
        heroText = 0xFFF6F3EC.toInt(),
        heroShadow = 0xB00D141E.toInt(),
        vinylDisc = 0xFF1B2738.toInt(),
        isLightCanvas = false
    )
}

internal fun formatReportDateRange(
    report: ListeningReport,
    today: LocalDate = LocalDate.now()
): String = when (report.period) {
    ListeningReportPeriod.YEAR -> {
        val endMonth = if (report.year == today.year) today.monthValue else 12
        val endDay = if (report.year == today.year) today.dayOfMonth else 31
        String.format(Locale.US, "%04d.01.01 — %02d.%02d", report.year, endMonth, endDay)
    }
    ListeningReportPeriod.MONTH -> {
        String.format(Locale.US, "%04d.%02d.01 — %02d.%02d", today.year, today.monthValue, today.monthValue, today.dayOfMonth)
    }
    ListeningReportPeriod.TODAY -> {
        String.format(Locale.US, "%04d.%02d.%02d", today.year, today.monthValue, today.dayOfMonth)
    }
}

internal fun formatHeroDurationNumberAndUnit(totalListenedMs: Long): Pair<String, String> {
    val safeMs = totalListenedMs.coerceAtLeast(0L)
    val totalMinutesFloat = safeMs / 60_000f
    return when {
        totalMinutesFloat >= 60f -> {
            val hours = safeMs / 3_600_000.0
            val num = if (hours >= 100.0) {
                "${hours.toInt()}"
            } else {
                String.format(Locale.US, "%.1f", hours)
            }
            num to "小时"
        }
        totalMinutesFloat >= 1f -> "${totalMinutesFloat.toInt()}" to "分钟"
        safeMs > 0L -> "${(safeMs / 1_000L).coerceAtLeast(1L)}" to "秒"
        else -> "0" to "分钟"
    }
}

internal fun computeTrackCompletionDots(
    bestCompletionRatio: Float,
    totalDots: Int = 16
): Int {
    if (totalDots <= 0) return 0
    if (bestCompletionRatio >= 0.99f) return totalDots
    val maxPartial = (totalDots - 2).coerceAtLeast(2)
    return (bestCompletionRatio * totalDots.toFloat()).toInt().coerceIn(2, maxPartial)
}

internal fun formatTrackCompletionLabel(stat: RankedTrackStat): String = when {
    stat.completedPlayCount > 0 -> "完播 ${stat.completedPlayCount} 次"
    stat.listenedMs < 60_000L -> "不足 1 分钟"
    else -> "听了 ${(stat.listenedMs / 60_000L).coerceAtLeast(1L)} 分钟"
}

internal fun poeticClosingLineFor(report: ListeningReport): String =
    report.closingQuote.takeIf { it.isNotBlank() } ?: ListeningReportBuilder.resolveClosingQuote(
        period = report.period,
        personaTitle = report.persona.title,
        topTrackTitle = report.topTracks.firstOrNull()?.track?.title,
        leadArtist = report.topArtists.firstOrNull()?.name,
        peakMonth = report.peakMonth,
        totalPlayCount = report.totalPlayCount,
        uniqueTrackCount = report.uniqueTrackCount,
        activeDays = report.activeDays,
        year = report.year
    )

internal fun computePersonaPearlActiveCount(report: ListeningReport, totalDots: Int): Int {
    if (!report.hasData || totalDots <= 0) return 0
    val ratio = when (report.period) {
        ListeningReportPeriod.YEAR -> {
            val yearDays = runCatching { Year.of(report.year).length() }.getOrDefault(365).coerceAtLeast(1)
            val dayShare = report.activeDays.toFloat() / yearDays.toFloat()
            val volumeShare = (report.totalPlayCount / 120f).coerceIn(0f, 1f)
            maxOf(dayShare, volumeShare * 0.85f)
        }
        ListeningReportPeriod.MONTH -> {
            val monthDays = runCatching { YearMonth.now().lengthOfMonth() }.getOrDefault(30).coerceAtLeast(1)
            val dayShare = report.activeDays.toFloat() / monthDays.toFloat()
            val volumeShare = (report.totalPlayCount / 40f).coerceIn(0f, 1f)
            maxOf(dayShare, volumeShare * 0.85f)
        }
        ListeningReportPeriod.TODAY -> {
            (report.totalListenedMs / 3_600_000f).coerceIn(0.15f, 1f)
        }
    }
    return (ratio.coerceIn(0.18f, 0.94f) * totalDots).toInt().coerceIn(3, totalDots)
}

/**
 * Generates a closed-tip mirrored acoustic spindle envelope in `[0f, 1f]` across [samples] points.
 * Both `t = 0` (`00:00`) and `t = 1` (`24:00`) taper cleanly closed to `0f` via `sin(PI * t)^0.28`.
 */
internal fun sampleClosedSpindleWave(hourlyMinutes: List<Int>, samples: Int = 96): FloatArray {
    val safeHours = if (hourlyMinutes.size == 24) {
        hourlyMinutes
    } else {
        List(24) { hourlyMinutes.getOrElse(it) { 0 } }
    }
    val maxVal = (safeHours.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()

    val anchorX = FloatArray(26)
    val anchorY = FloatArray(26)
    anchorX[0] = 0f
    anchorY[0] = 0f
    for (h in 0 until 24) {
        anchorX[h + 1] = (h + 0.5f) / 24f
        val norm = safeHours[h] / maxVal
        anchorY[h + 1] = if (norm > 0f) (0.16f + 0.84f * norm) else 0.06f
    }
    anchorX[25] = 1f
    anchorY[25] = 0f

    val out = FloatArray(samples)
    val denom = (samples - 1).coerceAtLeast(1).toFloat()
    var seg = 0
    for (i in 0 until samples) {
        val t = i / denom
        while (seg < anchorX.size - 2 && t > anchorX[seg + 1]) {
            seg++
        }
        val x0 = anchorX[seg]
        val x1 = anchorX[seg + 1]
        val localT = if (x1 > x0) ((t - x0) / (x1 - x0)).coerceIn(0f, 1f) else 0f
        val mu = (1f - cos(localT * PI).toFloat()) * 0.5f
        val raw = anchorY[seg] * (1f - mu) + anchorY[seg + 1] * mu
        val taper = sin(PI * t.toDouble()).coerceAtLeast(0.0).pow(0.28).toFloat()
        out[i] = (raw * taper).coerceIn(0f, 1f)
    }
    out[0] = 0f
    out[samples - 1] = 0f
    return out
}

internal fun findTopSeparatedPeaks(
    samples: FloatArray,
    maxPeaks: Int = 3,
    minSeparation: Int = 12
): List<Int> {
    if (samples.size < 5) return emptyList()
    val candidates = ArrayList<Int>()
    for (i in 2 until samples.size - 2) {
        val v = samples[i]
        if (v >= 0.25f && v >= samples[i - 1] && v >= samples[i + 1]) {
            candidates.add(i)
        }
    }
    candidates.sortByDescending { samples[it] }
    val selected = ArrayList<Int>(maxPeaks)
    for (idx in candidates) {
        if (selected.size >= maxPeaks) break
        if (selected.all { abs(it - idx) >= minSeparation }) {
            selected.add(idx)
        }
    }
    return selected
}

internal fun computePosterHeight(report: ListeningReport): Int = when (report.period) {
    ListeningReportPeriod.TODAY -> computeTodayPosterHeight(report)
    ListeningReportPeriod.MONTH -> computeMonthlyPosterHeight(report)
    ListeningReportPeriod.YEAR -> computeAnnualPosterHeight(report)
}

internal fun computeTodayPosterHeight(report: ListeningReport): Int {
    var y = 590f // Masthead (0..84) + gap (32) + Split Hero Bento (116..558) + gap (32)
    // Card 1 — Persona Blueprint (supports all 4–6 tags in 1–2 wrapped rows)
    val personaH = if (report.persona.tags.size > 3) 316f else 268f
    y += personaH + 28f

    // Card 2 — 24H Rhythm OR Collection
    val rhythmOrCollectionH = if (report.hasPreciseHourlyData) {
        356f + if (report.lateNightTrack != null) 66f else 0f
    } else {
        220f + report.platformShares.take(4).size * 58f
    }
    y += rhythmOrCollectionH + 28f

    // Card 3 — Selected Works (ALL up to 5 tracks)
    val tracksCount = report.topTracks.take(5).size
    if (tracksCount > 0) {
        y += (114f + tracksCount * 126f) + 28f
    }

    // Card 4 — Favorite Artists (ALL up to 5 artists)
    val artistsCount = report.topArtists.take(5).size
    if (artistsCount > 0) {
        val runners = (artistsCount - 1).coerceAtLeast(0)
        val artistsH = 266f + if (runners > 0) (24f + runners * 62f) else 0f
        y += artistsH + 32f
    }

    // Closing Quote (up to 3 lines) + Project Showcase & Scannable Download QR Footer
    y += 390f
    return y.toInt().coerceIn(
        ListeningReportPosterRenderer.MIN_POSTER_HEIGHT,
        ListeningReportPosterRenderer.MAX_POSTER_HEIGHT
    )
}

internal fun computeMonthlyPosterHeight(report: ListeningReport): Int {
    var h = 0f
    // Band 1: Sky-Blue Vinyl Hero + 3-col stat bar
    h += 424f
    // Band 2: Pitch-Black Circadian Wave
    h += 336f
    // Band 3: Acid-Lime Studio Matrix (Weekday/Weekend + FULL 7-col circular calendar)
    val ym = resolveMonthlyYearMonth(report)
    val calRows = (ym.lengthOfMonth() + 6) / 7
    h += 184f + (if (report.hasPreciseHourlyData) 94f else 0f) + calRows * 112f
    // Band 4: Warm Newsprint Heavy Rotation (#01 + ALL #02–#05)
    val tracksCount = report.topTracks.take(5).size
    if (tracksCount > 0) {
        val runners = (tracksCount - 1).coerceAtLeast(0)
        h += 376f + runners * 90f
    }
    // Band 5: Klein-Cobalt Artist Billing (#01 + ALL #02–#05)
    val artistsCount = report.topArtists.take(5).size
    if (artistsCount > 0) {
        val runners = (artistsCount - 1).coerceAtLeast(0)
        h += 310f + runners * 72f
    }
    // Band 6: Warm Newsprint Studio Telemetry (Discovery/Completion + Repeats + Depth(374) + Quote(3 lines) + QR Showcase Footer)
    h += 726f +
        (if (report.mostRepeatedTrack != null) 104f else 0f) +
        (if (report.sessionCount > 0) 374f else 0f)

    return h.toInt().coerceIn(
        ListeningReportPosterRenderer.MIN_POSTER_HEIGHT,
        ListeningReportPosterRenderer.MAX_POSTER_HEIGHT
    )
}

internal fun computeAnnualPosterHeight(report: ListeningReport): Int {
    var h = 0f
    // Chapter 0: Frameless Opening Stage (36 + 146 + 296 + 36 + 164 + 104 = 782) + 56 gap = 838
    h += 782f + 56f
    // Chapter 01: Frameless Annual Archetype + 4–6 slash tags
    val tagRowsH = if (report.persona.tags.size > 3) 114f else 60f
    h += (46f + 72f + 72f + tagRowsH) + 58f
    // Chapter 02: Frameless 12-Month Panoramic Skyline + 4-Season ledger + platform ribbon
    val hasPlatformOrMeta = report.platformShares.isNotEmpty() || report.peakHourLabel != null || report.longestStreakDays > 0
    h += (46f + 58f + 42f + 264f + 98f + if (hasPlatformOrMeta) 84f else 0f) + 58f
    // Chapter 03: Song of the Year #01 Spread + Frameless #02–#05
    val tracksCount = report.topTracks.take(5).size
    if (tracksCount > 0) {
        val runners = (tracksCount - 1).coerceAtLeast(0)
        h += (104f + 220f + runners * 108f) + 58f
    }
    // Chapter 04: Artist of the Year Portrait + Frameless #02–#05
    val artistsCount = report.topArtists.take(5).size
    if (artistsCount > 0) {
        val runners = (artistsCount - 1).coerceAtLeast(0)
        h += (104f + 174f + runners * 86f) + 58f
    }
    // Chapter 05: Midnight Soul Song + Frameless 4-col Archive Ledger
    val midnightH = if (report.lateNightTrack != null) 208f else 0f
    h += (midnightH + 148f) + 58f
    // Chapter 06: Dedicated Annual Poetic Epilogue (up to 3 lines) + QR Showcase Footer
    h += 466f

    return h.toInt().coerceIn(
        ListeningReportPosterRenderer.MIN_POSTER_HEIGHT,
        ListeningReportPosterRenderer.MAX_POSTER_HEIGHT
    )
}

object ListeningReportPosterRenderer {

    internal const val POSTER_WIDTH = 1080
    internal const val MIN_POSTER_HEIGHT = 1920
    internal const val MAX_POSTER_HEIGHT = 4600
    private const val MAX_CACHED_POSTERS = 5

    internal const val PROJECT_BRAND_TITLE = "轻雪音乐 · LX Pure"
    internal const val PROJECT_TAGLINE = "开源纯净双端原生音乐播放器 · Android & iOS"
    internal const val PROJECT_DOWNLOAD_DISPLAY_URL = "github.com/4everwrf/lx-pure/releases"
    internal const val PROJECT_DOWNLOAD_QR_URL = "https://github.com/4everwrf/lx-pure/releases"
    internal const val PROJECT_QR_CAPTION = "扫码获取下载"
    private const val QR_FOOTER_TOTAL_HEIGHT = 244f

    private val cachedDownloadQrMatrix: QrCodeMatrix by lazy {
        QrCodeMatrix.encode(PROJECT_DOWNLOAD_QR_URL)
    }

    data class SaveResult(
        val savedToGallery: Boolean,
        val displayMessage: String,
        val fallbackFile: File? = null
    )

    suspend fun savePosterToGallery(
        context: Context,
        imageLoader: ImageLoader,
        report: ListeningReport,
        theme: ReportPosterTheme = ReportPosterTheme.GLACIER
    ): Result<SaveResult> = withContext(Dispatchers.IO) {
        try {
            val pngBytes = renderPosterPngBytes(context, imageLoader, report, theme)
            val fileName = "LXPure_Journal_${report.period.name.lowercase(Locale.US)}_${theme.id}_${System.currentTimeMillis()}.png"

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = context.contentResolver
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/LXPure")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                    ?: error("无法创建相册图片条目")
                try {
                    resolver.openOutputStream(uri)?.use { out ->
                        out.write(pngBytes)
                        out.flush()
                    } ?: error("无法写入相册图片")
                    val complete = ContentValues().apply {
                        put(MediaStore.Images.Media.IS_PENDING, 0)
                    }
                    resolver.update(uri, complete, null, null)
                } catch (t: Throwable) {
                    runCatching { resolver.delete(uri, null, null) }
                    throw t
                }
                Result.success(
                    SaveResult(
                        savedToGallery = true,
                        displayMessage = "报告长图已保存至相册 Pictures/LXPure"
                    )
                )
            } else {
                val file = writePosterToCache(context, fileName, pngBytes)
                Result.success(
                    SaveResult(
                        savedToGallery = false,
                        displayMessage = "已生成报告长图，请选择保存或分享",
                        fallbackFile = file
                    )
                )
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            Result.failure(t)
        }
    }

    suspend fun buildShareIntent(
        context: Context,
        imageLoader: ImageLoader,
        report: ListeningReport,
        theme: ReportPosterTheme = ReportPosterTheme.GLACIER
    ): Result<Intent> = withContext(Dispatchers.IO) {
        try {
            val pngBytes = renderPosterPngBytes(context, imageLoader, report, theme)
            val fileName = "LXPure_Share_${report.period.name.lowercase(Locale.US)}_${theme.id}_${System.currentTimeMillis()}.png"
            val file = writePosterToCache(context, fileName, pngBytes)
            Result.success(buildShareIntentForFile(context, file, report))
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            Result.failure(t)
        }
    }

    fun buildShareIntentForFile(
        context: Context,
        file: File,
        report: ListeningReport
    ): Intent {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file
        )
        val shareIntent = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(
                Intent.EXTRA_TEXT,
                "我的 ${report.periodLabel} 聆听报告 · 「${report.persona.title}」 · 轻雪音乐 LX Pure"
            )
            clipData = ClipData.newRawUri("LX Pure Listening Journal", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return Intent.createChooser(shareIntent, "分享我的聆听报告").apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    private fun writePosterToCache(context: Context, fileName: String, pngBytes: ByteArray): File {
        val dir = File(context.cacheDir, "posters").apply { mkdirs() }
        pruneOldPosters(dir)
        val outFile = File(dir, fileName)
        FileOutputStream(outFile).use { fos ->
            fos.write(pngBytes)
            fos.flush()
        }
        return outFile
    }

    private fun pruneOldPosters(dir: File) {
        val existing = dir.listFiles()?.filter { it.isFile }?.sortedByDescending { it.lastModified() } ?: return
        if (existing.size >= MAX_CACHED_POSTERS) {
            existing.drop(MAX_CACHED_POSTERS - 1).forEach { runCatching { it.delete() } }
        }
    }

    private suspend fun renderPosterPngBytes(
        context: Context,
        imageLoader: ImageLoader,
        report: ListeningReport,
        theme: ReportPosterTheme
    ): ByteArray {
        // Preload ALL covers needed across full-length posters (top 5 tracks + top 5 artists + lateNight + mostRepeated)
        val candidateUrls = LinkedHashSet<String>()
        report.topTracks.take(5).forEach { stat ->
            stat.track.coverUrl?.takeIf { it.isNotBlank() }?.let { candidateUrls.add(it) }
        }
        report.topArtists.take(5).forEach { artist ->
            artist.coverUrl?.takeIf { it.isNotBlank() }?.let { candidateUrls.add(it) }
        }
        report.lateNightTrack?.track?.coverUrl?.takeIf { it.isNotBlank() }?.let { candidateUrls.add(it) }
        report.mostRepeatedTrack?.track?.coverUrl?.takeIf { it.isNotBlank() }?.let { candidateUrls.add(it) }

        val coverBitmaps = HashMap<String, Bitmap>(candidateUrls.size)
        coroutineScope {
            candidateUrls.take(12).map { url ->
                async {
                    url to loadCoverBitmapSafely(context, imageLoader, url)
                }
            }.awaitAll().forEach { (url, bmp) ->
                if (bmp != null) {
                    coverBitmaps[url] = bmp
                }
            }
        }

        val targetHeight = computePosterHeight(report)

        return withContext(Dispatchers.Default) {
            val bitmap = Bitmap.createBitmap(POSTER_WIDTH, targetHeight, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(bitmap)
                when (report.period) {
                    ListeningReportPeriod.TODAY -> drawLiteraryJournalPoster(canvas, targetHeight, report, theme, coverBitmaps)
                    ListeningReportPeriod.MONTH -> drawMonthlyVinylPressPoster(canvas, targetHeight, report, coverBitmaps)
                    ListeningReportPeriod.YEAR -> drawAnnualReplayCollectorPoster(canvas, targetHeight, report, coverBitmaps)
                }
                val out = ByteArrayOutputStream(384 * 1024)
                bitmap.compress(Bitmap.CompressFormat.PNG, 95, out)
                out.toByteArray()
            } finally {
                bitmap.recycle()
            }
        }
    }

    private suspend fun loadCoverBitmapSafely(
        context: Context,
        imageLoader: ImageLoader,
        coverUrl: String
    ): Bitmap? {
        return withTimeoutOrNull(3_200L) {
            try {
                val request = ImageRequest.Builder(context)
                    .data(coverUrl)
                    .allowHardware(false)
                    .memoryCachePolicy(CachePolicy.DISABLED)
                    .size(320, 320)
                    .build()
                val res = imageLoader.execute(request) as? SuccessResult
                (res?.drawable as? BitmapDrawable)?.bitmap
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                null
            }
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // EDITION 1 LONG POSTER — TODAY: ORBIS MIDNIGHT GLACIER BLUEPRINT (FULL HEIGHT)
    // ─────────────────────────────────────────────────────────────────────────

    private fun drawLiteraryJournalPoster(
        canvas: Canvas,
        canvasHeight: Int,
        report: ListeningReport,
        theme: ReportPosterTheme,
        coverBitmaps: Map<String, Bitmap>
    ) {
        val w = POSTER_WIDTH.toFloat()
        val h = canvasHeight.toFloat()
        val spec = posterPaletteFor(theme)
        val today = LocalDate.now()
        val dateRange = formatReportDateRange(report, today)

        val serifRegular = Typeface.create(Typeface.SERIF, Typeface.NORMAL)
        val serifBold = Typeface.create(Typeface.SERIF, Typeface.BOLD)
        val monoRegular = Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)
        val monoBold = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        val sansRegular = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)

        // 1. Solid Canvas + Deterministic Concentric Ripple Constellations along full height
        canvas.drawColor(spec.bg)
        canvas.save()
        canvas.clipRect(0f, 90f, w, h)
        drawRippleConstellation(canvas, 210f, 185f, spec.rippleColor, seed = 11)
        drawRippleConstellation(canvas, 290f, 470f, spec.rippleColor, seed = 23)
        drawRippleConstellation(canvas, 195f, h * 0.45f, spec.rippleColor, seed = 37)
        drawRippleConstellation(canvas, 890f, h * 0.68f, spec.rippleColor, seed = 43)
        drawRippleConstellation(canvas, 900f, h - 180f, spec.rippleColor, seed = 53)
        canvas.restore()

        // 2. Top Masthead (y: 42..84)
        val mastLeftPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 22f
            typeface = monoBold
            letterSpacing = 0.08f
        }
        val mastRightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 21f
            typeface = monoRegular
            letterSpacing = 0.04f
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("LX PURE  /  LISTENING", 44f, 68f, mastLeftPaint)
        canvas.drawText(dateRange, w - 44f, 68f, mastRightPaint)

        val horizonPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(spec.blueprintStroke, 115)
            strokeWidth = 2f
        }
        canvas.drawLine(44f, 84f, w - 44f, 84f, horizonPaint)

        // 3. Asymmetric Split Hero (y: 116..558)
        canvas.drawRoundRect(
            RectF(44f, 116f, 430f, 396f),
            26f,
            26f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = spec.leftSlab }
        )

        val pillSpecs = buildHeroPills(report, today)
        val pillFrames = listOf(
            RectF(58f, 152f, 58f + 292f, 152f + 106f),
            RectF(164f, 288f, 164f + 272f, 288f + 106f),
            RectF(68f, 424f, 68f + 282f, 424f + 106f)
        )
        pillFrames.forEachIndexed { idx, rect ->
            val (label, value, suffix) = pillSpecs[idx]
            drawFloatingMetricPill(
                canvas = canvas,
                rect = rect,
                label = label,
                value = value,
                suffix = suffix,
                spec = spec,
                serifBold = serifBold,
                sansRegular = sansRegular
            )
        }

        val heroRect = RectF(456f, 116f, 1036f, 558f)
        canvas.drawRoundRect(
            heroRect,
            30f,
            30f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = spec.heroCard }
        )
        canvas.drawRoundRect(
            heroRect,
            30f,
            30f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.accent, 64)
                style = Paint.Style.STROKE
                strokeWidth = 2f
            }
        )

        val heroTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.heroText
            textSize = 56f
            typeface = serifBold
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("今日聆听", 1000f, 198f, heroTitlePaint)

        val (heroNumber, heroUnit) = formatHeroDurationNumberAndUnit(report.totalListenedMs)
        val heroNumSize = when {
            heroNumber.length >= 6 -> 126f
            heroNumber.length == 5 -> 154f
            else -> 190f
        }
        val heroShadowPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.heroShadow
            textSize = heroNumSize
            typeface = serifBold
            textAlign = Paint.Align.RIGHT
        }
        val heroNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.heroText
            textSize = heroNumSize
            typeface = serifBold
            textAlign = Paint.Align.RIGHT
        }
        val maxHeroNumWidth = heroRect.width() - 72f
        while (heroNumPaint.measureText(heroNumber) > maxHeroNumWidth && heroNumPaint.textSize > 64f) {
            heroNumPaint.textSize -= 4f
        }
        heroShadowPaint.textSize = heroNumPaint.textSize
        canvas.drawText(heroNumber, 1006f, 424f, heroShadowPaint)
        canvas.drawText(heroNumber, 1000f, 418f, heroNumPaint)

        val heroUnitPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFDCE7F3.toInt()
            textSize = 34f
            typeface = serifBold
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText(heroUnit, 1000f, 508f, heroUnitPaint)

        // Dynamic vertical cursor starts cleanly at y = 590
        var y = 590f

        // 4. Blueprint Card 1 — ◎ 本期画像  PERSONA (all 4–6 rich tags!)
        val personaH = if (report.persona.tags.size > 3) 316f else 268f
        val personaRect = RectF(44f, y, 1036f, y + personaH)
        drawBlueprintCardFrame(
            canvas = canvas,
            rect = personaRect,
            chineseTitle = "本期画像",
            englishTag = "PERSONA",
            spec = spec,
            serifBold = serifBold,
            monoRegular = monoRegular
        )
        val personaTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 36f
            typeface = serifBold
        }
        val personaMetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 23f
            typeface = serifRegular
            textAlign = Paint.Align.RIGHT
        }
        val metaSummary = "${report.uniqueTrackCount} 首曲目 · ${report.uniqueArtistCount} 位创作者"
        val metaWidth = personaMetaPaint.measureText(metaSummary)
        val maxPersonaW = personaRect.width() - 60f - metaWidth - 20f
        canvas.drawText(
            ellipsize(report.persona.title, personaTitlePaint, maxPersonaW),
            personaRect.left + 30f,
            personaRect.top + 124f,
            personaTitlePaint
        )
        canvas.drawText(metaSummary, personaRect.right - 30f, personaRect.top + 122f, personaMetaPaint)

        val activeDots = computePersonaPearlActiveCount(report, 24)
        drawPearlProgressLine(
            canvas = canvas,
            left = personaRect.left + 30f,
            right = personaRect.right - 30f,
            cy = personaRect.top + 154f,
            totalDots = 24,
            activeDots = activeDots,
            dotRadius = 5.4f,
            activeColor = spec.accent,
            inactiveColor = withAlpha(spec.blueprintStroke, 76)
        )

        val playsPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 21f
            typeface = sansRegular
            textAlign = Paint.Align.RIGHT
        }
        val playsStr = "累计播放 ${report.totalPlayCount} 次"
        val playsW = playsPaint.measureText(playsStr)
        val subPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 21f
            typeface = sansRegular
        }
        canvas.drawText(
            ellipsize(report.persona.subtitle, subPaint, personaRect.width() - 60f - playsW - 20f),
            personaRect.left + 30f,
            personaRect.top + 194f,
            subPaint
        )
        canvas.drawText(playsStr, personaRect.right - 30f, personaRect.top + 194f, playsPaint)

        // Wrapped rich tag chips (all 4–6 tags)
        val tagPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 20f
            typeface = sansRegular
        }
        val tagStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(spec.blueprintStroke, 115)
            style = Paint.Style.STROKE
            strokeWidth = 1.6f
        }
        var tagX = personaRect.left + 30f
        var tagY = personaRect.top + 218f
        val tagMaxRight = personaRect.right - 30f
        report.persona.tags.take(6).forEach { tag ->
            val label = "# $tag"
            val chipW = tagPaint.measureText(label) + 34f
            if (tagX + chipW > tagMaxRight && tagX > personaRect.left + 31f) {
                tagX = personaRect.left + 30f
                tagY += 46f
            }
            val chipRect = RectF(tagX, tagY, (tagX + chipW).coerceAtMost(tagMaxRight), tagY + 36f)
            canvas.drawRoundRect(chipRect, 18f, 18f, tagStrokePaint)
            canvas.drawText(label, chipRect.left + 17f, chipRect.top + 25f, tagPaint)
            tagX += chipW + 14f
        }

        y += personaH + 28f

        // 5. Blueprint Card 2 — Full-Width ◎ 一日节律  24H RHYTHM (or ◎ 曲库馆藏 COLLECTION)
        if (report.hasPreciseHourlyData) {
            val rhythmH = 356f + if (report.lateNightTrack != null) 66f else 0f
            val rhythmRect = RectF(44f, y, 1036f, y + rhythmH)
            drawBlueprintCardFrame(
                canvas = canvas,
                rect = rhythmRect,
                chineseTitle = "一日节律",
                englishTag = "24H RHYTHM",
                spec = spec,
                serifBold = serifBold,
                monoRegular = monoRegular
            )
            drawSpindleRhythmCardContent(
                canvas = canvas,
                rect = rhythmRect,
                report = report,
                spec = spec,
                serifRegular = serifRegular,
                monoRegular = monoRegular
            )
            y += rhythmH + 28f
        } else {
            val shares = report.platformShares.take(4)
            val collH = 220f + shares.size * 58f
            val collRect = RectF(44f, y, 1036f, y + collH)
            drawBlueprintCardFrame(
                canvas = canvas,
                rect = collRect,
                chineseTitle = "曲库馆藏",
                englishTag = "COLLECTION",
                spec = spec,
                serifBold = serifBold,
                monoRegular = monoRegular
            )
            drawCollectionCardContent(
                canvas = canvas,
                rect = collRect,
                report = report,
                spec = spec,
                serifBold = serifBold,
                sansRegular = sansRegular
            )
            y += collH + 28f
        }

        // 6. Blueprint Card 3 — ◎ 相伴作品  SELECTED WORKS (ALL 5 Tracks!)
        val tracks = report.topTracks.take(5)
        if (tracks.isNotEmpty()) {
            val worksH = 114f + tracks.size * 126f
            val worksRect = RectF(44f, y, 1036f, y + worksH)
            drawBlueprintCardFrame(
                canvas = canvas,
                rect = worksRect,
                chineseTitle = "相伴作品",
                englishTag = "SELECTED WORKS",
                spec = spec,
                serifBold = serifBold,
                monoRegular = monoRegular
            )
            drawSelectedWorksContent(
                canvas = canvas,
                rect = worksRect,
                tracks = tracks,
                coverBitmaps = coverBitmaps,
                spec = spec,
                serifBold = serifBold,
                serifRegular = serifRegular,
                monoBold = monoBold,
                sansRegular = sansRegular
            )
            y += worksH + 28f
        }

        // 7. Blueprint Card 4 — ◎ 偏爱创作者  FAVORITE ARTISTS (ALL 5 Artists!)
        val artists = report.topArtists.take(5)
        if (artists.isNotEmpty()) {
            val runners = artists.drop(1)
            val artistsH = 266f + if (runners.isNotEmpty()) (24f + runners.size * 62f) else 0f
            val artistsRect = RectF(44f, y, 1036f, y + artistsH)
            drawBlueprintCardFrame(
                canvas = canvas,
                rect = artistsRect,
                chineseTitle = "偏爱创作者",
                englishTag = "FAVORITE ARTISTS",
                spec = spec,
                serifBold = serifBold,
                monoRegular = monoRegular
            )
            drawFullFavoriteArtistsContent(
                canvas = canvas,
                rect = artistsRect,
                report = report,
                coverBitmaps = coverBitmaps,
                spec = spec,
                serifBold = serifBold,
                serifRegular = serifRegular,
                monoRegular = monoRegular,
                sansRegular = sansRegular
            )
            y += artistsH + 32f
        }

        // 8. Dedicated Daily Poetic Closing Quote + Masthead Footer (ZERO disclaimers!)
        val quotePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 27f
            typeface = serifRegular
        }
        val quoteH = drawWrappedText(
            canvas = canvas,
            text = poeticClosingLineFor(report),
            paint = quotePaint,
            left = 44f,
            top = y,
            width = (w - 88f).toInt(),
            alignment = Layout.Alignment.ALIGN_NORMAL,
            lineSpacingMult = 1.42f,
            maxLines = 3
        )

        val footerLineY = (h - QR_FOOTER_TOTAL_HEIGHT).coerceAtLeast(y + quoteH + 24f)
        canvas.drawLine(44f, footerLineY, w - 44f, footerLineY, horizonPaint)
        drawProjectQrShowcaseFooter(
            canvas = canvas,
            left = 44f,
            right = w - 44f,
            topY = footerLineY + 22f,
            editionStamp = "私人聆听报告  ·  $dateRange",
            titleColor = spec.ink,
            taglineColor = spec.inkSub,
            urlColor = spec.accent,
            stampColor = spec.inkMuted,
            qrBorderColor = withAlpha(spec.blueprintStroke, 180),
            qrBorderStrokeWidth = 1.8f,
            qrCornerRadius = 12f,
            titleTypeface = serifBold,
            bodyTypeface = sansRegular,
            monoBold = monoBold,
            monoRegular = monoRegular
        )
    }

    private fun buildHeroPills(
        report: ListeningReport,
        today: LocalDate
    ): List<Triple<String, String, String>> {
        val third = if (report.peakHour != null) {
            Triple("高峰时段", String.format(Locale.US, "%02d:00", report.peakHour), "")
        } else {
            Triple("邂逅歌手", "${report.uniqueArtistCount}", " 位")
        }
        return if (report.period == ListeningReportPeriod.TODAY) {
            listOf(
                Triple("今日播放", "${report.totalPlayCount}", " 次"),
                Triple("听过曲目", "${report.uniqueTrackCount}", " 首"),
                third
            )
        } else {
            val totalSpan = if (report.period == ListeningReportPeriod.YEAR) {
                runCatching { Year.of(report.year).length() }.getOrDefault(365)
            } else {
                YearMonth.of(today.year, today.monthValue).lengthOfMonth()
            }
            listOf(
                Triple("活跃天数", "${report.activeDays}", " / ${totalSpan}天"),
                Triple("最长连续", "${report.longestStreakDays}", " 天"),
                third
            )
        }
    }

    private fun drawRippleConstellation(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        rippleColor: Int,
        seed: Int
    ) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 2f
        }
        var state = seed * 747796405 + 289133645
        val offsets = arrayOf(
            0f to 0f,
            -95f to -54f,
            84f to -72f,
            -70f to 78f,
            92f to 62f,
            18f to -118f
        )
        offsets.forEachIndexed { idx, (dx, dy) ->
            state = state * 1664525 + 1013904223
            val rBase = (16f + ((state ushr 24) and 0x1F) * 1.15f).coerceAtLeast(1f)
            val alpha = 22 + (idx % 3) * 14
            paint.color = withAlpha(rippleColor, alpha)
            canvas.drawCircle(cx + dx, cy + dy, rBase, paint)
            if (idx % 2 == 0) {
                paint.color = withAlpha(rippleColor, alpha + 10)
                canvas.drawCircle(cx + dx, cy + dy, (rBase * 0.52f).coerceAtLeast(1f), paint)
            }
        }
    }

    private fun drawConcentricNode(
        canvas: Canvas,
        cx: Float,
        cy: Float,
        outerR: Float,
        color: Int
    ) {
        val safeR = outerR.coerceAtLeast(1f)
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            strokeWidth = 2f
        }
        canvas.drawCircle(cx, cy, safeR, strokePaint)
        canvas.drawCircle(cx, cy, (safeR * 0.42f).coerceAtLeast(1f), Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
        })
    }

    private fun drawFloatingMetricPill(
        canvas: Canvas,
        rect: RectF,
        label: String,
        value: String,
        suffix: String,
        spec: PosterPaletteSpec,
        serifBold: Typeface,
        sansRegular: Typeface
    ) {
        canvas.drawRoundRect(
            rect,
            24f,
            24f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = spec.floatPillBg }
        )
        canvas.drawRoundRect(
            rect,
            24f,
            24f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.floatPillBorder
                style = Paint.Style.STROKE
                strokeWidth = 2f
            }
        )

        drawConcentricNode(canvas, rect.left + 26f, rect.top + 32f, 8f, spec.accent)

        val lblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 20f
            typeface = sansRegular
        }
        canvas.drawText(label, rect.left + 44f, rect.top + 39f, lblPaint)

        val valPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 36f
            typeface = serifBold
        }
        val valX = rect.left + 22f
        val valY = rect.bottom - 20f
        canvas.drawText(value, valX, valY, valPaint)

        if (suffix.isNotEmpty()) {
            val valW = valPaint.measureText(value)
            val sufPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.inkSub
                textSize = 20f
                typeface = serifBold
            }
            val maxSufW = (rect.right - 16f) - (valX + valW + 4f)
            if (maxSufW > 18f) {
                canvas.drawText(ellipsize(suffix, sufPaint, maxSufW), valX + valW + 4f, valY - 2f, sufPaint)
            }
        }
    }

    private fun drawBlueprintCardFrame(
        canvas: Canvas,
        rect: RectF,
        chineseTitle: String,
        englishTag: String,
        spec: PosterPaletteSpec,
        serifBold: Typeface,
        monoRegular: Typeface
    ) {
        canvas.drawRoundRect(
            rect,
            26f,
            26f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = spec.cardBg }
        )
        canvas.drawRoundRect(
            rect,
            26f,
            26f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.blueprintStroke
                style = Paint.Style.STROKE
                strokeWidth = 2f
            }
        )

        drawConcentricNode(canvas, rect.left + 32f, rect.top + 42f, 9f, spec.accent)

        val cnPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 26f
            typeface = serifBold
        }
        val cnX = rect.left + 52f
        canvas.drawText(chineseTitle, cnX, rect.top + 51f, cnPaint)

        val enPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 19f
            typeface = monoRegular
            letterSpacing = 0.08f
        }
        val cnW = cnPaint.measureText(chineseTitle)
        canvas.drawText(englishTag, cnX + cnW + 16f, rect.top + 50f, enPaint)

        drawAcousticHorizonLine(
            canvas = canvas,
            left = rect.left + 28f,
            right = rect.right - 28f,
            y = rect.top + 74f,
            color = withAlpha(spec.blueprintStroke, 130)
        )
    }

    private fun drawAcousticHorizonLine(
        canvas: Canvas,
        left: Float,
        right: Float,
        y: Float,
        color: Int
    ) {
        val width = right - left
        val notchFractions = floatArrayOf(0.24f, 0.44f, 0.68f, 0.84f)
        val notchHalfW = 14f
        val notchDip = 6f
        val path = Path()
        val steps = 120
        for (i in 0..steps) {
            val t = i / steps.toFloat()
            val x = left + width * t
            var dy = 0f
            for (nf in notchFractions) {
                val dist = abs(x - (left + width * nf))
                if (dist < notchHalfW) {
                    val u = dist / notchHalfW
                    dy = -notchDip * (0.5f * (1f + cos(u * PI).toFloat()))
                    break
                }
            }
            if (i == 0) path.moveTo(x, y + dy) else path.lineTo(x, y + dy)
        }
        canvas.drawPath(
            path,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.color = color
                style = Paint.Style.STROKE
                strokeWidth = 1.8f
            }
        )
    }

    private fun drawPearlProgressLine(
        canvas: Canvas,
        left: Float,
        right: Float,
        cy: Float,
        totalDots: Int,
        activeDots: Int,
        dotRadius: Float,
        activeColor: Int,
        inactiveColor: Int
    ) {
        if (totalDots <= 0) return
        val safeR = dotRadius.coerceAtLeast(1f)
        val span = (right - left - safeR * 2f).coerceAtLeast(1f)
        val step = if (totalDots > 1) span / (totalDots - 1).toFloat() else 0f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        for (i in 0 until totalDots) {
            val cx = left + safeR + step * i
            paint.color = if (i < activeDots) activeColor else inactiveColor
            canvas.drawCircle(cx, cy, safeR, paint)
        }
    }

    private fun drawSpindleRhythmCardContent(
        canvas: Canvas,
        rect: RectF,
        report: ListeningReport,
        spec: PosterPaletteSpec,
        serifRegular: Typeface,
        monoRegular: Typeface
    ) {
        val left = rect.left + 34f
        val right = rect.right - 34f
        val width = right - left
        val midY = rect.top + 180f
        val halfH = 74f

        val samples = sampleClosedSpindleWave(report.hourlyMinutes, samples = 96)
        val denom = (samples.size - 1).coerceAtLeast(1).toFloat()

        val poly = Path()
        val upperPath = Path()
        val lowerPath = Path()
        for (i in samples.indices) {
            val x = left + width * (i / denom)
            val amp = samples[i] * halfH
            val uy = midY - amp
            val ly = midY + amp
            if (i == 0) {
                poly.moveTo(x, midY)
                upperPath.moveTo(x, uy)
                lowerPath.moveTo(x, ly)
            } else {
                poly.lineTo(x, uy)
                upperPath.lineTo(x, uy)
                lowerPath.lineTo(x, ly)
            }
        }
        for (i in samples.indices.reversed()) {
            val x = left + width * (i / denom)
            val amp = samples[i] * halfH
            poly.lineTo(x, midY + amp)
        }
        poly.close()

        canvas.drawPath(
            poly,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.accent, 56)
                style = Paint.Style.FILL
            }
        )

        canvas.drawLine(
            left,
            midY,
            right,
            midY,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.accent, 185)
                strokeWidth = 2f
            }
        )

        val envelopePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.accent
            style = Paint.Style.STROKE
            strokeWidth = 3f
            strokeJoin = Paint.Join.ROUND
            strokeCap = Paint.Cap.ROUND
        }
        canvas.drawPath(upperPath, envelopePaint)
        canvas.drawPath(lowerPath, envelopePaint)

        val peaks = findTopSeparatedPeaks(samples, maxPeaks = 3, minSeparation = 14)
        peaks.forEach { idx ->
            val px = left + width * (idx / denom)
            val amp = samples[idx] * halfH
            val r = (amp * 0.24f).coerceIn(6f, 15f)
            drawConcentricNode(canvas, px, midY, r, spec.accent)
        }

        val tickPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 18f
            typeface = monoRegular
            textAlign = Paint.Align.CENTER
        }
        val ticks = listOf("00", "06", "12", "18", "24")
        ticks.forEachIndexed { idx, label ->
            val tx = left + width * (idx / 4f)
            canvas.drawText(label, tx, rect.top + 286f, tickPaint)
        }

        val peakPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 23f
            typeface = serifRegular
        }
        val countRightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 20f
            typeface = monoRegular
            textAlign = Paint.Align.RIGHT
        }
        val peakText = report.peakHourLabel?.let { "高峰 · $it" } ?: "全天节律"
        canvas.drawText(peakText, left, rect.top + 328f, peakPaint)
        canvas.drawText("累计 ${report.totalPlayCount} 次聆听", right, rect.top + 328f, countRightPaint)

        report.lateNightTrack?.let { late ->
            val divY = rect.top + 354f
            canvas.drawLine(
                left,
                divY,
                right,
                divY,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = withAlpha(spec.blueprintStroke, 90)
                    strokeWidth = 1.6f
                }
            )
            val latePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.ink
                textSize = 22f
                typeface = serifRegular
            }
            val lateStr = "☾ 深夜相伴 · 《${late.track.title}》 — ${late.track.artist}"
            canvas.drawText(ellipsize(lateStr, latePaint, width), left, divY + 40f, latePaint)
        }
    }

    private fun drawCollectionCardContent(
        canvas: Canvas,
        rect: RectF,
        report: ListeningReport,
        spec: PosterPaletteSpec,
        serifBold: Typeface,
        sansRegular: Typeface
    ) {
        val left = rect.left + 32f
        val right = rect.right - 32f
        val lblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 22f
            typeface = sansRegular
        }
        val pctPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 20f
            typeface = sansRegular
            textAlign = Paint.Align.RIGHT
        }

        val shares = report.platformShares.take(4)
        var cy = rect.top + 114f
        shares.forEach { share ->
            canvas.drawText(share.label, left, cy, lblPaint)
            canvas.drawText("${(share.ratio * 100).toInt()}% · ${share.count} 次", right, cy, pctPaint)
            val active = (share.ratio * 20f).toInt().coerceIn(1, 20)
            drawPearlProgressLine(
                canvas = canvas,
                left = left,
                right = right,
                cy = cy + 20f,
                totalDots = 20,
                activeDots = active,
                dotRadius = 4.6f,
                activeColor = spec.accent,
                inactiveColor = withAlpha(spec.blueprintStroke, 76)
            )
            cy += 58f
        }

        canvas.drawLine(
            left,
            cy + 4f,
            right,
            cy + 4f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.blueprintStroke, 90)
                strokeWidth = 1.6f
            }
        )

        val stats = listOf(
            "喜欢" to "${report.favoritesCount}",
            "歌单" to "${report.playlistsCount}",
            "收录" to "${report.totalPlaylistTracksCount}",
            "离线" to "${report.downloadsCount}"
        )
        val colW = (right - left) / 4f
        val valPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 32f
            typeface = serifBold
            textAlign = Paint.Align.CENTER
        }
        val capPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 19f
            typeface = sansRegular
            textAlign = Paint.Align.CENTER
        }
        stats.forEachIndexed { idx, (label, value) ->
            val sx = left + colW * idx + colW / 2f
            canvas.drawText(value, sx, cy + 50f, valPaint)
            canvas.drawText(label, sx, cy + 80f, capPaint)
        }
    }

    private fun drawSelectedWorksContent(
        canvas: Canvas,
        rect: RectF,
        tracks: List<RankedTrackStat>,
        coverBitmaps: Map<String, Bitmap>,
        spec: PosterPaletteSpec,
        serifBold: Typeface,
        serifRegular: Typeface,
        monoBold: Typeface,
        sansRegular: Typeface
    ) {
        val dividerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(spec.blueprintStroke, 86)
            strokeWidth = 1.6f
        }
        val trackNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.accent
            textSize = 19f
            typeface = monoBold
            letterSpacing = 0.10f
        }
        val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 30f
            typeface = serifBold
        }
        val artistPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 21f
            typeface = sansRegular
        }
        val countPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 23f
            typeface = serifRegular
            textAlign = Paint.Align.RIGHT
        }

        tracks.forEachIndexed { idx, stat ->
            val rowY = rect.top + 102f + idx * 126f
            if (idx > 0) {
                canvas.drawLine(rect.left + 32f, rowY - 18f, rect.right - 32f, rowY - 18f, dividerPaint)
            }

            val coverLeft = rect.left + 32f
            val coverTop = rowY
            val coverSize = 88f
            val vinylCx = coverLeft + 74f
            val vinylCy = coverTop + coverSize / 2f
            val vinylR = 40f

            canvas.drawCircle(vinylCx, vinylCy, vinylR, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.vinylDisc
            })
            val groovePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.accent, 88)
                style = Paint.Style.STROKE
                strokeWidth = 1.6f
            }
            canvas.drawCircle(vinylCx, vinylCy, vinylR * 0.78f, groovePaint)
            canvas.drawCircle(vinylCx, vinylCy, vinylR * 0.54f, groovePaint)
            canvas.drawCircle(vinylCx, vinylCy, 10.5f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.accent
            })
            canvas.drawCircle(vinylCx, vinylCy, 3.8f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.bg
            })

            val coverRect = RectF(coverLeft, coverTop, coverLeft + coverSize, coverTop + coverSize)
            drawPosterCoverBitmap(
                canvas = canvas,
                rect = coverRect,
                bmp = stat.track.coverUrl?.let { coverBitmaps[it] },
                cornerRadius = 14f,
                fallbackBg = spec.heroCard,
                fallbackAccent = spec.accent
            )
            canvas.drawRoundRect(
                coverRect,
                14f,
                14f,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = withAlpha(spec.blueprintStroke, 150)
                    style = Paint.Style.STROKE
                    strokeWidth = 1.8f
                }
            )

            val tx = rect.left + 170f
            val rightMeterLeft = rect.right - 32f - 204f
            val maxTextW = (rightMeterLeft - tx - 22f).coerceAtLeast(180f)

            canvas.drawText(String.format(Locale.US, "TRACK %02d", idx + 1), tx, coverTop + 18f, trackNumPaint)
            canvas.drawText(ellipsize(stat.track.title, titlePaint, maxTextW), tx, coverTop + 53f, titlePaint)
            canvas.drawText(ellipsize(stat.track.artist, artistPaint, maxTextW), tx, coverTop + 82f, artistPaint)

            val activeDots = computeTrackCompletionDots(stat.bestCompletionRatio, totalDots = 16)
            drawPearlProgressLine(
                canvas = canvas,
                left = rightMeterLeft,
                right = rect.right - 32f,
                cy = coverTop + 26f,
                totalDots = 16,
                activeDots = activeDots,
                dotRadius = 3.9f,
                activeColor = spec.accent,
                inactiveColor = withAlpha(spec.blueprintStroke, 76)
            )
            canvas.drawText(formatTrackCompletionLabel(stat), rect.right - 32f, coverTop + 73f, countPaint)
        }
    }

    private fun drawFullFavoriteArtistsContent(
        canvas: Canvas,
        rect: RectF,
        report: ListeningReport,
        coverBitmaps: Map<String, Bitmap>,
        spec: PosterPaletteSpec,
        serifBold: Typeface,
        serifRegular: Typeface,
        monoRegular: Typeface,
        sansRegular: Typeface
    ) {
        val lead = report.topArtists.firstOrNull() ?: return
        val others = report.topArtists.drop(1).take(4)
        val maxListened = lead.listenedMs.coerceAtLeast(1L)
        val left = rect.left + 32f
        val right = rect.right - 32f

        // Lead #01 circular avatar + info
        val avSize = 86f
        val avRect = RectF(left, rect.top + 102f, left + avSize, rect.top + 102f + avSize)
        drawPosterCoverBitmap(
            canvas = canvas,
            rect = avRect,
            bmp = lead.coverUrl?.let { coverBitmaps[it] },
            cornerRadius = avSize / 2f,
            fallbackBg = spec.heroCard,
            fallbackAccent = spec.accent
        )
        canvas.drawCircle(
            avRect.centerX(),
            avRect.centerY(),
            avSize / 2f + 2f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(spec.accent, 185)
                style = Paint.Style.STROKE
                strokeWidth = 2.2f
            }
        )

        val tx = avRect.right + 22f
        val maxW = (right - tx).coerceAtLeast(160f)
        val leadNamePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.ink
            textSize = 34f
            typeface = serifBold
        }
        val leadStatPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkSub
            textSize = 21f
            typeface = sansRegular
        }
        val leadSongPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.accent
            textSize = 21f
            typeface = serifRegular
        }
        canvas.drawText(ellipsize(lead.name, leadNamePaint, maxW), tx, avRect.top + 32f, leadNamePaint)
        canvas.drawText(
            ellipsize("${lead.distinctTracks} 首作品 · 播放 ${lead.playCount} 次", leadStatPaint, maxW),
            tx,
            avRect.top + 64f,
            leadStatPaint
        )
        if (lead.topTrackTitle.isNotBlank()) {
            canvas.drawText(
                ellipsize("常听《${lead.topTrackTitle}》", leadSongPaint, maxW),
                tx,
                avRect.top + 92f,
                leadSongPaint
            )
        }

        var cursorY = rect.top + 214f
        if (others.isNotEmpty()) {
            canvas.drawLine(
                left,
                cursorY,
                right,
                cursorY,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = withAlpha(spec.blueprintStroke, 85)
                    strokeWidth = 1.6f
                }
            )
            cursorY += 24f

            val rankPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.inkMuted
                textSize = 21f
                typeface = monoRegular
            }
            val namePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.ink
                textSize = 25f
                typeface = serifBold
            }
            val cntPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = spec.inkSub
                textSize = 19f
                typeface = monoRegular
                textAlign = Paint.Align.RIGHT
            }
            val meterLeft = right - 188f

            others.forEachIndexed { idx, artist ->
                val ratio = (artist.listenedMs.toFloat() / maxListened.toFloat()).coerceIn(0.14f, 1f)
                val dots = (ratio * 14f).toInt().coerceIn(2, 14)
                canvas.drawText(String.format(Locale.US, "%02d", idx + 2), left, cursorY + 26f, rankPaint)
                canvas.drawText(
                    ellipsize(artist.name, namePaint, (meterLeft - left - 68f).coerceAtLeast(160f)),
                    left + 48f,
                    cursorY + 26f,
                    namePaint
                )
                drawPearlProgressLine(
                    canvas = canvas,
                    left = meterLeft,
                    right = right,
                    cy = cursorY + 12f,
                    totalDots = 14,
                    activeDots = dots,
                    dotRadius = 3.5f,
                    activeColor = spec.accent,
                    inactiveColor = withAlpha(spec.blueprintStroke, 76)
                )
                canvas.drawText("${artist.playCount} 次", right, cursorY + 38f, cntPaint)
                cursorY += 62f
            }
        }

        val summaryPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = spec.inkMuted
            textSize = 21f
            typeface = serifRegular
        }
        canvas.drawText("共与 ${report.uniqueArtistCount} 位创作者相遇", left, cursorY + 26f, summaryPaint)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // EDITION 2 LONG POSTER — MONTH: ALL 6 FULL EDITORIAL BANDS (ZERO OMISSIONS)
    // ─────────────────────────────────────────────────────────────────────────

    private fun drawMonthlyVinylPressPoster(
        canvas: Canvas,
        canvasHeight: Int,
        report: ListeningReport,
        coverBitmaps: Map<String, Bitmap>
    ) {
        val w = POSTER_WIDTH.toFloat()
        val h = canvasHeight.toFloat()
        val skyBlue = 0xFFB5DAEE.toInt()
        val ink = 0xFF111318.toInt()
        val pitchBlack = 0xFF0C0E12.toInt()
        val amber = 0xFFF2B84B.toInt()
        val amberBright = 0xFFFFDE85.toInt()
        val burntOrange = 0xFFDC4B2A.toInt()
        val acidLime = 0xFFD6F16D.toInt()
        val newsprint = 0xFFF5F3EE.toInt()
        val kleinBlue = 0xFF1C45B8.toInt()

        val sansBold = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        val sansRegular = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        val serifRegular = Typeface.create(Typeface.SERIF, Typeface.NORMAL)
        val monoBold = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        val monoRegular = Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)
        val dateRange = formatReportDateRange(report, LocalDate.now())

        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

        var bandTop = 0f

        // ── BAND 1: Sky-Blue Vinyl Hero (height = 424) ──
        val band1H = 424f
        fillPaint.color = skyBlue
        canvas.drawRect(0f, bandTop, w, bandTop + band1H, fillPaint)

        canvas.save()
        canvas.clipRect(0f, bandTop, w, bandTop + 324f)
        val discCx = w - 26f
        val discCy = bandTop + 158f
        val discR = 204f
        fillPaint.color = withAlpha(ink, 42)
        canvas.drawCircle(discCx - 8f, discCy + 10f, discR + 6f, fillPaint)
        fillPaint.color = ink
        canvas.drawCircle(discCx, discCy, discR, fillPaint)
        strokePaint.strokeWidth = 2f
        floatArrayOf(0.92f, 0.85f, 0.78f, 0.71f, 0.64f, 0.56f, 0.48f).forEachIndexed { idx, factor ->
            strokePaint.color = withAlpha(Color.WHITE, if (idx % 2 == 0) 36 else 22)
            canvas.drawCircle(discCx, discCy, discR * factor, strokePaint)
        }
        fillPaint.color = burntOrange
        canvas.drawCircle(discCx, discCy, discR * 0.34f, fillPaint)
        strokePaint.color = withAlpha(ink, 140)
        canvas.drawCircle(discCx, discCy, discR * 0.27f, strokePaint)
        fillPaint.color = skyBlue
        canvas.drawCircle(discCx, discCy, 11f, fillPaint)

        val armPath = Path().apply {
            moveTo(w - 52f, bandTop + 34f)
            lineTo(w - 86f, bandTop + 190f)
            lineTo(w - 154f, bandTop + 272f)
        }
        strokePaint.apply {
            color = 0xFFD6DEE6.toInt()
            strokeWidth = 9f
            strokeCap = Paint.Cap.ROUND
            pathEffect = null
        }
        canvas.drawPath(armPath, strokePaint)
        fillPaint.color = 0xFF2B313C.toInt()
        canvas.drawCircle(w - 52f, bandTop + 34f, 22f, fillPaint)
        fillPaint.color = 0xFFD6DEE6.toInt()
        canvas.drawCircle(w - 52f, bandTop + 34f, 11f, fillPaint)
        fillPaint.color = amber
        canvas.drawCircle(w - 154f, bandTop + 272f, 6f, fillPaint)
        canvas.restore()

        val monoSubPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 178)
            textSize = 20f
            typeface = monoBold
            letterSpacing = 0.08f
        }
        canvas.drawText("VINYL PRESS // ${report.periodLabel}", 48f, bandTop + 62f, monoSubPaint)
        val (heroNum, heroUnitEn) = formatMonthlyHeroDuration(report.totalListenedMs)
        val heroNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = when {
                heroNum.length >= 5 -> 92f
                heroNum.length == 4 -> 114f
                else -> 138f
            }
            typeface = sansBold
        }
        canvas.drawText(heroNum, 46f, bandTop + 208f, heroNumPaint)

        val unitPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 22f
            typeface = monoBold
            letterSpacing = 0.12f
        }
        val unitW = unitPaint.measureText(heroUnitEn) + 34f
        val pillRect = RectF(48f, bandTop + 228f, 48f + unitW, bandTop + 268f)
        fillPaint.color = ink
        canvas.drawRoundRect(pillRect, 8f, 8f, fillPaint)
        canvas.drawText(heroUnitEn, pillRect.left + 17f, pillRect.top + 28f, unitPaint)

        val heroMetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 195)
            textSize = 22f
            typeface = sansRegular
        }
        canvas.drawText(
            "本月聆听 · 落针 ${report.totalPlayCount} 次",
            pillRect.right + 16f,
            bandTop + 257f,
            heroMetaPaint
        )

        fillPaint.color = ink
        canvas.drawRect(0f, bandTop + 324f, w, bandTop + 326f, fillPaint)
        val colW = (w - 96f) / 3f
        val heroStats = listOf(
            "${report.uniqueTrackCount}" to "落针唱片",
            "${report.completedTrackPlays}" to "完播曲目",
            "${report.longestStreakDays} 天" to "最长连听"
        )
        val statValPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = 36f
            typeface = sansBold
        }
        val statLblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 180)
            textSize = 19f
            typeface = sansRegular
        }
        heroStats.forEachIndexed { idx, (value, label) ->
            val x0 = 48f + idx * colW
            if (idx > 0) {
                canvas.drawRect(x0 - 16f, bandTop + 344f, x0 - 14f, bandTop + 406f, fillPaint)
            }
            canvas.drawText(value, x0, bandTop + 374f, statValPaint)
            canvas.drawText(label, x0, bandTop + 404f, statLblPaint)
        }
        bandTop += band1H

        // ── BAND 2: Pitch-Black Circadian Wave (height = 336) ──
        val band2H = 336f
        fillPaint.color = pitchBlack
        canvas.drawRect(0f, bandTop, w, bandTop + band2H, fillPaint)
        val kickerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = amber
            textSize = 20f
            typeface = monoBold
            letterSpacing = 0.10f
        }
        val plusPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(Color.WHITE, 180)
            textSize = 28f
            typeface = monoBold
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("CIRCADIAN WAVE // 24H", 48f, bandTop + 48f, kickerPaint)
        canvas.drawText("+", w - 48f, bandTop + 50f, plusPaint)

        val (moodTitle, moodWindow) = resolveMonthlyCircadianMood(report.peakHour, report.hasPreciseHourlyData)
        val moodPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 42f
            typeface = sansBold
        }
        canvas.drawText(moodTitle, 48f, bandTop + 104f, moodPaint)
        val windowPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFF8B93A1.toInt()
            textSize = 20f
            typeface = monoRegular
        }
        canvas.drawText(moodWindow, 48f + moodPaint.measureText(moodTitle) + 18f, bandTop + 102f, windowPaint)

        if (report.hasPreciseHourlyData && report.peakHour != null) {
            val badgeText = String.format(Locale.US, "PEAK HOUR / %02d:00", report.peakHour)
            val badgeTxtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = pitchBlack
                textSize = 19f
                typeface = monoBold
            }
            val bw = badgeTxtPaint.measureText(badgeText) + 28f
            val bRect = RectF(w - 48f - bw, bandTop + 68f, w - 48f, bandTop + 108f)
            fillPaint.color = amber
            canvas.drawRoundRect(bRect, 6f, 6f, fillPaint)
            canvas.drawText(badgeText, bRect.left + 14f, bRect.top + 27f, badgeTxtPaint)
        }

        val waveLeft = 48f
        val waveRight = w - 48f
        val horizonY = bandTop + 236f
        val dashPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(amber, 120)
            strokeWidth = 2f
            style = Paint.Style.STROKE
            pathEffect = DashPathEffect(floatArrayOf(12f, 10f), 0f)
        }
        canvas.drawLine(waveLeft, horizonY, waveRight, horizonY, dashPaint)

        val slotW = (waveRight - waveLeft) / 24f
        val barW = slotW * 0.56f
        val safeHours = List(24) { report.hourlyMinutes.getOrElse(it) { 0 } }
        val maxHourVal = (safeHours.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()
        for (hIdx in 0 until 24) {
            val cx = waveLeft + slotW * hIdx + slotW / 2f
            val left = cx - barW / 2f
            if (report.hasPreciseHourlyData) {
                val v = safeHours[hIdx]
                val isPeak = hIdx == report.peakHour && v > 0
                if (v > 0) {
                    val norm = (v / maxHourVal).coerceIn(0.12f, 1f)
                    val upH = norm * 96f
                    val downH = norm * 36f
                    fillPaint.color = if (isPeak) amberBright else amber
                    canvas.drawRoundRect(RectF(left, horizonY - upH, left + barW, horizonY), 3f, 3f, fillPaint)
                    if (isPeak) {
                        canvas.drawCircle(cx, horizonY - upH - 12f, 5f, fillPaint)
                    }
                    fillPaint.color = withAlpha(amber, if (isPeak) 72 else 42)
                    canvas.drawRoundRect(RectF(left, horizonY + 5f, left + barW, horizonY + 5f + downH), 2f, 2f, fillPaint)
                } else {
                    fillPaint.color = withAlpha(amber, 55)
                    canvas.drawRect(left, horizonY - 6f, left + barW, horizonY, fillPaint)
                }
            } else {
                val pulseH = 14f + ((hIdx * 7) % 5) * 6f
                fillPaint.color = withAlpha(amber, 65)
                canvas.drawRoundRect(RectF(left, horizonY - pulseH, left + barW, horizonY), 2f, 2f, fillPaint)
            }
        }
        val tickPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFF7B8392.toInt()
            textSize = 18f
            typeface = monoRegular
        }
        listOf("00:00" to 0f, "06:00" to 0.25f, "12:00" to 0.50f, "18:00" to 0.75f, "23:00" to 1f).forEach { (lbl, frac) ->
            tickPaint.textAlign = when {
                frac <= 0f -> Paint.Align.LEFT
                frac >= 1f -> Paint.Align.RIGHT
                else -> Paint.Align.CENTER
            }
            canvas.drawText(lbl, waveLeft + (waveRight - waveLeft) * frac, bandTop + 306f, tickPaint)
        }
        bandTop += band2H

        // ── BAND 3: Acid-Lime Studio Matrix (Weekday/Weekend + FULL 7-Col Circular Calendar) ──
        val yearMonth = resolveMonthlyYearMonth(report)
        val daysInMonth = yearMonth.lengthOfMonth()
        val calRows = (daysInMonth + 6) / 7
        val band3H = 184f + (if (report.hasPreciseHourlyData) 94f else 0f) + calRows * 112f
        fillPaint.color = acidLime
        canvas.drawRect(0f, bandTop, w, bandTop + band3H, fillPaint)
        kickerPaint.color = ink
        plusPaint.color = ink
        canvas.drawText("MONTHLY STUDIO MATRIX", 48f, bandTop + 50f, kickerPaint)
        canvas.drawText("+", w - 48f, bandTop + 52f, plusPaint)

        var matrixY = bandTop + 76f
        if (report.hasPreciseHourlyData) {
            val weekdayPct = (report.weekdayListenRatio * 100f).coerceIn(0f, 100f)
            val weekendPct = (100f - weekdayPct).coerceIn(0f, 100f)
            val ratioLeftPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 24f
                typeface = monoBold
            }
            val ratioRightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(ink, 185)
                textSize = 24f
                typeface = monoBold
                textAlign = Paint.Align.RIGHT
            }
            canvas.drawText(String.format(Locale.US, "工作日 %.1f%%", weekdayPct), 48f, matrixY + 22f, ratioLeftPaint)
            canvas.drawText(String.format(Locale.US, "周末 %.1f%%", weekendPct), w - 48f, matrixY + 22f, ratioRightPaint)

            val barRect = RectF(48f, matrixY + 36f, w - 48f, matrixY + 58f)
            val splitW = barRect.width() * report.weekdayListenRatio.coerceIn(0f, 1f)
            strokePaint.apply {
                color = ink
                strokeWidth = 2.6f
                pathEffect = null
            }
            canvas.drawRect(barRect, strokePaint)
            if (splitW > 2f) {
                fillPaint.color = ink
                canvas.drawRect(barRect.left, barRect.top, barRect.left + splitW, barRect.bottom, fillPaint)
            }
            matrixY += 94f
        }

        val activeDaySet = extractActiveDaysForMonth(report.activeDayKeys, yearMonth)
        val activeBadgeCount = if (activeDaySet.isNotEmpty()) activeDaySet.size else report.activeDays

        val activeBadgeText = "$activeBadgeCount/$daysInMonth ACTIVE DAYS"
        val limeBadgePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = acidLime
            textSize = 20f
            typeface = monoBold
        }
        val abw = limeBadgePaint.measureText(activeBadgeText) + 30f
        val abRect = RectF(48f, matrixY, 48f + abw, matrixY + 38f)
        fillPaint.color = ink
        canvas.drawRoundRect(abRect, 6f, 6f, fillPaint)
        canvas.drawText(activeBadgeText, abRect.left + 15f, abRect.top + 26f, limeBadgePaint)

        val calTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = 22f
            typeface = sansBold
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("本月活跃记录 · 本月日历", w - 48f, matrixY + 26f, calTitlePaint)

        // FULL 7-Column Circular Month Calendar matching MonthlyStudioMatrixBand 1:1
        val gridTop = matrixY + 64f
        val cols = 7
        val cellW = (w - 96f) / cols.toFloat()
        val rowPitch = 112f
        val circleR = 45f
        val activeDayTxtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 26f
            typeface = monoBold
            textAlign = Paint.Align.CENTER
        }
        val inactiveDayTxtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 130)
            textSize = 24f
            typeface = monoRegular
            textAlign = Paint.Align.CENTER
        }
        val dottedRingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(acidLime, 175)
            style = Paint.Style.STROKE
            strokeWidth = 2f
            pathEffect = DashPathEffect(floatArrayOf(5f, 5f), 0f)
        }
        for (day in 1..daysInMonth) {
            val idx = day - 1
            val r = idx / cols
            val c = idx % cols
            val cx = 48f + c * cellW + cellW / 2f
            val cy = gridTop + r * rowPitch + circleR
            val isActive = day in activeDaySet
            if (isActive) {
                fillPaint.color = ink
                canvas.drawCircle(cx, cy, circleR, fillPaint)
                canvas.drawCircle(cx, cy, (circleR - 8f).coerceAtLeast(1f), dottedRingPaint)
                canvas.drawText("$day", cx, cy + 9f, activeDayTxtPaint)
            } else {
                strokePaint.apply {
                    color = withAlpha(ink, 70)
                    strokeWidth = 2f
                    pathEffect = null
                }
                canvas.drawCircle(cx, cy, circleR, strokePaint)
                canvas.drawText("$day", cx, cy + 8f, inactiveDayTxtPaint)
            }
        }
        bandTop += band3H

        // ── BAND 4: Warm Newsprint — HEAVY ROTATION (#01 + ALL #02–#05) ──
        val topTracks = report.topTracks.take(5)
        val totalMs = report.totalListenedMs.coerceAtLeast(1L)
        if (topTracks.isNotEmpty()) {
            val runners = topTracks.drop(1)
            val band4H = 376f + runners.size * 90f
            fillPaint.color = newsprint
            canvas.drawRect(0f, bandTop, w, bandTop + band4H, fillPaint)
            kickerPaint.color = withAlpha(ink, 165)
            plusPaint.color = ink
            canvas.drawText("HEAVY ROTATION", 48f, bandTop + 50f, kickerPaint)
            canvas.drawText("+", w - 48f, bandTop + 52f, plusPaint)

            val bandTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 46f
                typeface = sansBold
            }
            canvas.drawText("常听黑胶", 48f, bandTop + 108f, bandTitlePaint)

            val hollowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(ink, 82)
                style = Paint.Style.STROKE
                strokeWidth = 3f
                textSize = 76f
                typeface = sansBold
                textAlign = Paint.Align.RIGHT
            }
            canvas.drawText("#01", w - 48f, bandTop + 114f, hollowPaint)

            val hero = topTracks[0]
            val heroTop = bandTop + 142f
            val coverSize = 172f
            val vCx = 48f + 148f
            val vCy = heroTop + coverSize / 2f
            fillPaint.color = ink
            canvas.drawCircle(vCx, vCy, 78f, fillPaint)
            strokePaint.apply {
                color = withAlpha(Color.WHITE, 42)
                strokeWidth = 1.8f
                pathEffect = null
            }
            canvas.drawCircle(vCx, vCy, 64f, strokePaint)
            canvas.drawCircle(vCx, vCy, 48f, strokePaint)
            fillPaint.color = amber
            canvas.drawCircle(vCx, vCy, 25f, fillPaint)
            fillPaint.color = burntOrange
            canvas.drawCircle(vCx, vCy, 12f, fillPaint)
            fillPaint.color = newsprint
            canvas.drawCircle(vCx, vCy, 5f, fillPaint)

            val coverRect = RectF(48f, heroTop, 48f + coverSize, heroTop + coverSize)
            drawPosterCoverBitmap(canvas, coverRect, hero.track.coverUrl?.let { coverBitmaps[it] }, 6f, ink, amber)
            strokePaint.apply {
                color = ink
                strokeWidth = 2.2f
            }
            canvas.drawRoundRect(coverRect, 6f, 6f, strokePaint)

            val tx = 298f
            val maxTw = w - 48f - tx
            val heroTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 33f
                typeface = sansBold
            }
            val heroArtistPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(ink, 165)
                textSize = 23f
                typeface = sansRegular
            }
            val heroShare = (hero.listenedMs.toFloat() / totalMs.toFloat()).coerceIn(0f, 1f)
            canvas.drawText(ellipsize(hero.track.title, heroTitlePaint, maxTw), tx, heroTop + 42f, heroTitlePaint)
            canvas.drawText(ellipsize(hero.track.artist, heroArtistPaint, maxTw), tx, heroTop + 80f, heroArtistPaint)
            val shareStr = "${formatMonthlyDurationCn(hero.listenedMs)} · 占总时长 ${
                String.format(Locale.US, "%.1f%%", heroShare * 100f)
            }"
            canvas.drawText(ellipsize(shareStr, monoSubPaint, maxTw), tx, heroTop + 126f, monoSubPaint)
            fillPaint.color = withAlpha(ink, 38)
            canvas.drawRect(tx, heroTop + 144f, w - 48f, heroTop + 156f, fillPaint)
            fillPaint.color = ink
            canvas.drawRect(tx, heroTop + 144f, tx + maxTw * heroShare.coerceIn(0.10f, 1f), heroTop + 156f, fillPaint)

            // ALL #02–#05 runners
            val maxTrackMs = hero.listenedMs.coerceAtLeast(1L)
            val rankNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 28f
                typeface = monoBold
            }
            val rowTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 24f
                typeface = sansBold
            }
            val rowArtistPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(ink, 158)
                textSize = 19f
                typeface = sansRegular
            }
            val rowDurPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 22f
                typeface = monoBold
                textAlign = Paint.Align.RIGHT
            }
            runners.forEachIndexed { idx, stat ->
                val ry = bandTop + 346f + idx * 90f
                fillPaint.color = withAlpha(ink, 36)
                canvas.drawRect(48f, ry, w - 48f, ry + 2f, fillPaint)
                canvas.drawText(String.format(Locale.US, "%02d", idx + 2), 48f, ry + 54f, rankNumPaint)
                val thumbRect = RectF(104f, ry + 16f, 162f, ry + 74f)
                drawPosterCoverBitmap(canvas, thumbRect, stat.track.coverUrl?.let { coverBitmaps[it] }, 4f, ink, amber)
                val maxTitleW = (w - 48f - 182f - 108f).coerceAtLeast(220f)
                canvas.drawText(ellipsize(stat.track.title, rowTitlePaint, maxTitleW), 182f, ry + 40f, rowTitlePaint)
                canvas.drawText(ellipsize(stat.track.artist, rowArtistPaint, maxTitleW), 182f, ry + 64f, rowArtistPaint)
                canvas.drawText(formatMonthlyCompactDurationEn(stat.listenedMs), w - 48f, ry + 48f, rowDurPaint)
                val ratio = (stat.listenedMs.toFloat() / maxTrackMs.toFloat()).coerceIn(0.08f, 1f)
                val barRight = w - 156f
                fillPaint.color = withAlpha(ink, 32)
                canvas.drawRect(182f, ry + 74f, barRight, ry + 80f, fillPaint)
                fillPaint.color = ink
                canvas.drawRect(182f, ry + 74f, 182f + (barRight - 182f) * ratio, ry + 80f, fillPaint)
            }
            bandTop += band4H
        }

        // ── BAND 5: Klein-Cobalt Royal Blue — ARTIST BILLING (#01 + ALL #02–#05) ──
        val topArtists = report.topArtists.take(5)
        if (topArtists.isNotEmpty()) {
            val leadArtist = topArtists[0]
            val artistRunners = topArtists.drop(1)
            val band5H = 310f + artistRunners.size * 72f
            fillPaint.color = kleinBlue
            canvas.drawRect(0f, bandTop, w, bandTop + band5H, fillPaint)
            kickerPaint.color = withAlpha(Color.WHITE, 190)
            plusPaint.color = Color.WHITE
            canvas.drawText("ARTIST BILLING", 48f, bandTop + 50f, kickerPaint)
            canvas.drawText("+", w - 48f, bandTop + 52f, plusPaint)

            val bandTitleWhite = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                textSize = 46f
                typeface = sansBold
            }
            canvas.drawText("偏爱创作者", 48f, bandTop + 108f, bandTitleWhite)

            val artistPillText = "${report.uniqueArtistCount} ARTISTS"
            val apPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 20f
                typeface = monoBold
            }
            val apw = apPaint.measureText(artistPillText) + 30f
            val apRect = RectF(w - 48f - apw, bandTop + 72f, w - 48f, bandTop + 110f)
            fillPaint.color = acidLime
            canvas.drawRoundRect(apRect, 6f, 6f, fillPaint)
            canvas.drawText(artistPillText, apRect.left + 15f, apRect.top + 26f, apPaint)

            val totalArtMs = report.topArtists.sumOf { it.listenedMs }.coerceAtLeast(totalMs).coerceAtLeast(1L)
            val leadPct = (leadArtist.listenedMs.toFloat() / totalArtMs.toFloat() * 100f).coerceIn(0f, 100f)
            val leadNamePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                textSize = 52f
                typeface = sansBold
            }
            canvas.drawText(ellipsize(leadArtist.name, leadNamePaint, w - 96f), 48f, bandTop + 190f, leadNamePaint)

            val limeMetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = acidLime
                textSize = 23f
                typeface = monoBold
            }
            val whiteMetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(Color.WHITE, 224)
                textSize = 22f
                typeface = monoRegular
                textAlign = Paint.Align.RIGHT
            }
            canvas.drawText(String.format(Locale.US, "01 / %.1f%%", leadPct), 48f, bandTop + 234f, limeMetaPaint)
            canvas.drawText(
                "${formatMonthlyDurationCn(leadArtist.listenedMs)} · ${leadArtist.playCount} 次",
                w - 48f,
                bandTop + 234f,
                whiteMetaPaint
            )
            fillPaint.color = Color.WHITE
            canvas.drawRect(48f, bandTop + 250f, w - 48f, bandTop + 254f, fillPaint)

            val runnerNamePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                textSize = 26f
                typeface = sansBold
            }
            artistRunners.forEachIndexed { idx, artist ->
                val ay = bandTop + 302f + idx * 72f
                val pct = (artist.listenedMs.toFloat() / totalArtMs.toFloat() * 100f).coerceIn(0f, 100f)
                val barRatio = (artist.listenedMs.toFloat() / leadArtist.listenedMs.coerceAtLeast(1L).toFloat()).coerceIn(0.12f, 1f)
                canvas.drawText(String.format(Locale.US, "%02d", idx + 2), 48f, ay, limeMetaPaint)
                canvas.drawText(ellipsize(artist.name, runnerNamePaint, w - 340f), 102f, ay, runnerNamePaint)
                canvas.drawText(
                    String.format(Locale.US, "%.1f%% · %s", pct, formatMonthlyCompactDurationEn(artist.listenedMs)),
                    w - 48f,
                    ay,
                    whiteMetaPaint
                )
                fillPaint.color = withAlpha(Color.WHITE, 55)
                canvas.drawRect(48f, ay + 14f, w - 48f, ay + 19f, fillPaint)
                fillPaint.color = Color.WHITE
                canvas.drawRect(48f, ay + 14f, 48f + (w - 96f) * barRatio, ay + 19f, fillPaint)
            }
            bandTop += band5H
        }

        // ── BAND 6: Warm Newsprint — FULL STUDIO TELEMETRY + END OF SIDE ──
        fillPaint.color = newsprint
        canvas.drawRect(0f, bandTop, w, h, fillPaint)
        kickerPaint.color = withAlpha(ink, 165)
        plusPaint.color = ink
        canvas.drawText("STUDIO TELEMETRY", 48f, bandTop + 50f, kickerPaint)
        canvas.drawText("+", w - 48f, bandTop + 52f, plusPaint)

        val band6TitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = 44f
            typeface = sansBold
        }
        canvas.drawText("探索与沉浸", 48f, bandTop + 106f, band6TitlePaint)

        var ty = bandTop + 136f
        val safePlays = report.totalPlayCount.coerceAtLeast(1).toFloat()
        val discoveryPct = ((report.uniqueTrackCount / safePlays) * 100f).coerceIn(0f, 100f)
        val completionPct = ((report.completedTrackPlays / safePlays) * 100f).coerceIn(0f, 100f)
        val repeatRatio = (report.repeatPlayCount / safePlays).coerceIn(0f, 1f)

        val boxGap = 20f
        val boxW = (w - 96f - boxGap) / 2f
        val boxH = 114f
        drawMonthlyPosterBox(
            canvas = canvas,
            rect = RectF(48f, ty, 48f + boxW, ty + boxH),
            kicker = "首次探索",
            value = String.format(Locale.US, "%.1f%%", discoveryPct),
            caption = "${report.uniqueTrackCount} 首",
            ink = ink,
            sansBold = sansBold,
            monoBold = monoBold,
            monoRegular = monoRegular
        )
        drawMonthlyPosterBox(
            canvas = canvas,
            rect = RectF(48f + boxW + boxGap, ty, w - 48f, ty + boxH),
            kicker = "完播率",
            value = String.format(Locale.US, "%.1f%%", completionPct),
            caption = "${report.completedTrackPlays} 次完播",
            ink = ink,
            sansBold = sansBold,
            monoBold = monoBold,
            monoRegular = monoRegular
        )
        ty += boxH + 26f

        // Repeat Play Bar
        val repLeftPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = 23f
            typeface = sansBold
        }
        val repRightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 175)
            textSize = 20f
            typeface = monoBold
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("重听 ${report.repeatPlayCount} 次", 48f, ty + 20f, repLeftPaint)
        canvas.drawText(String.format(Locale.US, "%.1f%% REPEAT", repeatRatio * 100f), w - 48f, ty + 20f, repRightPaint)
        val repBarRect = RectF(48f, ty + 34f, w - 48f, ty + 50f)
        strokePaint.apply {
            color = ink
            strokeWidth = 2f
            pathEffect = null
        }
        canvas.drawRect(repBarRect, strokePaint)
        if (repeatRatio > 0f) {
            fillPaint.color = ink
            canvas.drawRect(
                repBarRect.left,
                repBarRect.top,
                repBarRect.left + repBarRect.width() * repeatRatio.coerceIn(0.06f, 1f),
                repBarRect.bottom,
                fillPaint
            )
        }
        ty += 68f

        // Most Repeated Track Card
        report.mostRepeatedTrack?.let { repeated ->
            val repCardRect = RectF(48f, ty, w - 48f, ty + 84f)
            strokePaint.apply {
                color = ink
                strokeWidth = 2f
            }
            canvas.drawRoundRect(repCardRect, 8f, 8f, strokePaint)
            val repCoverRect = RectF(repCardRect.left + 16f, repCardRect.top + 14f, repCardRect.left + 72f, repCardRect.top + 70f)
            drawPosterCoverBitmap(canvas, repCoverRect, repeated.track.coverUrl?.let { coverBitmaps[it] }, 6f, ink, amber)
            val repTagPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = burntOrange
                textSize = 18f
                typeface = monoBold
            }
            val repTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 23f
                typeface = sansBold
            }
            val repTextX = repCoverRect.right + 18f
            val repMaxW = repCardRect.right - 20f - repTextX
            canvas.drawText("最常重听 · 循环 ${repeated.playCount} 次", repTextX, repCardRect.top + 34f, repTagPaint)
            canvas.drawText(
                ellipsize("${repeated.track.title} — ${repeated.track.artist}", repTitlePaint, repMaxW),
                repTextX,
                repCardRect.top + 64f,
                repTitlePaint
            )
            ty += 104f
        }

        // Session Depth Sub-Block (if sessionCount > 0)
        if (report.sessionCount > 0) {
            fillPaint.color = withAlpha(ink, 42)
            canvas.drawRect(48f, ty + 4f, w - 48f, ty + 6f, fillPaint)
            ty += 28f

            val depthHeadPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 28f
                typeface = sansBold
            }
            canvas.drawText("聆听深度", 48f, ty + 24f, depthHeadPaint)
            canvas.drawText("${report.sessionCount} SESSIONS", w - 48f, ty + 24f, repRightPaint)
            ty += 42f

            drawMonthlyPosterBox(
                canvas = canvas,
                rect = RectF(48f, ty, 48f + boxW, ty + boxH),
                kicker = "平均时长",
                value = formatSessionMmSs(report.averageSessionMs),
                caption = "单次连续声景",
                ink = ink,
                sansBold = sansBold,
                monoBold = monoBold,
                monoRegular = monoRegular
            )
            drawMonthlyPosterBox(
                canvas = canvas,
                rect = RectF(48f + boxW + boxGap, ty, w - 48f, ty + boxH),
                kicker = "最长时长",
                value = formatSessionMmSs(report.longestSessionMs),
                caption = "沉浸峰值纪录",
                ink = ink,
                sansBold = sansBold,
                monoBold = monoBold,
                monoRegular = monoRegular
            )
            ty += boxH + 22f

            // 3-Column Session Depth Breakdown (<10m / 10–30m / 深听 ≥30m)
            val bucketRect = RectF(48f, ty, w - 48f, ty + 148f)
            strokePaint.apply {
                color = ink
                strokeWidth = 2f
            }
            canvas.drawRoundRect(bucketRect, 8f, 8f, strokePaint)

            val maxBucket = maxOf(
                report.shortSessionCount,
                report.mediumSessionCount,
                report.deepSessionCount,
                1
            ).toFloat()
            val buckets = listOf(
                Triple("<10m", report.shortSessionCount, withAlpha(ink, 140)),
                Triple("10–30m", report.mediumSessionCount, ink),
                Triple("深听 ≥30m", report.deepSessionCount, burntOrange)
            )
            val bColW = (bucketRect.width() - 48f) / 3f
            val bCntPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                textSize = 23f
                typeface = monoBold
                textAlign = Paint.Align.CENTER
            }
            val bLblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(ink, 185)
                textSize = 18f
                typeface = monoBold
                textAlign = Paint.Align.CENTER
            }
            val barBaseY = bucketRect.top + 108f
            buckets.forEachIndexed { idx, (label, count, color) ->
                val cx = bucketRect.left + 24f + bColW * idx + bColW / 2f
                val ratio = (count / maxBucket).coerceIn(0f, 1f)
                val barH = if (count > 0) (ratio * 58f).coerceAtLeast(12f) else 5f
                val bw = bColW * 0.56f
                canvas.drawText("$count", cx, bucketRect.top + 34f, bCntPaint)
                fillPaint.color = if (count > 0) color else withAlpha(ink, 36)
                canvas.drawRect(cx - bw / 2f, barBaseY - barH, cx + bw / 2f, barBaseY, fillPaint)
                canvas.drawText(label, cx, bucketRect.top + 134f, bLblPaint)
            }
            ty += 168f
        }

        // Dedicated Monthly Poetic Quote + Editorial Colophon Footer
        val monthQuotePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 215)
            textSize = 24f
            typeface = serifRegular
        }
        val quoteH = drawWrappedText(
            canvas = canvas,
            text = poeticClosingLineFor(report),
            paint = monthQuotePaint,
            left = 48f,
            top = ty + 8f,
            width = (w - 96f).toInt(),
            alignment = Layout.Alignment.ALIGN_NORMAL,
            lineSpacingMult = 1.42f,
            maxLines = 3
        )

        val footerY = (h - QR_FOOTER_TOTAL_HEIGHT).coerceAtLeast(ty + 8f + quoteH + 24f)
        fillPaint.color = ink
        canvas.drawRect(48f, footerY, w - 48f, footerY + 2.4f, fillPaint)
        drawProjectQrShowcaseFooter(
            canvas = canvas,
            left = 48f,
            right = w - 48f,
            topY = footerY + 22f,
            editionStamp = "LX PURE AUDIO PRESS // $dateRange",
            titleColor = ink,
            taglineColor = withAlpha(ink, 192),
            urlColor = ink,
            stampColor = withAlpha(ink, 150),
            qrBorderColor = ink,
            qrBorderStrokeWidth = 2.0f,
            qrCornerRadius = 6f,
            titleTypeface = sansBold,
            bodyTypeface = sansRegular,
            monoBold = monoBold,
            monoRegular = monoRegular
        )
    }

    private fun drawMonthlyPosterBox(
        canvas: Canvas,
        rect: RectF,
        kicker: String,
        value: String,
        caption: String,
        ink: Int,
        sansBold: Typeface,
        monoBold: Typeface,
        monoRegular: Typeface
    ) {
        canvas.drawRoundRect(
            rect,
            8f,
            8f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ink
                style = Paint.Style.STROKE
                strokeWidth = 2f
            }
        )
        val kPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 168)
            textSize = 19f
            typeface = sansBold
        }
        val vPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            textSize = 36f
            typeface = monoBold
        }
        val cPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ink, 175)
            textSize = 18f
            typeface = monoRegular
        }
        canvas.drawText(kicker, rect.left + 18f, rect.top + 30f, kPaint)
        canvas.drawText(value, rect.left + 18f, rect.top + 72f, vPaint)
        canvas.drawText(ellipsize(caption, cPaint, rect.width() - 36f), rect.left + 18f, rect.top + 100f, cPaint)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // EDITION 3 LONG POSTER — YEAR: FRAMELESS VELVET OBSIDIAN EDITORIAL ART BOOK
    // (ZERO PILL CAPSULES, ZERO BOXED GLASS CARDS, ZERO COLLISIONS, ZERO CUT-OFF)
    // ─────────────────────────────────────────────────────────────────────────

    private fun drawAnnualReplayCollectorPoster(
        canvas: Canvas,
        canvasHeight: Int,
        report: ListeningReport,
        coverBitmaps: Map<String, Bitmap>
    ) {
        val w = POSTER_WIDTH.toFloat()
        val h = canvasHeight.toFloat()
        val obsidian = 0xFF07090F.toInt()
        val obsidianDeep = 0xFF0B101D.toInt()
        val champagneBright = 0xFFF8E7C6.toInt()
        val champagne = 0xFFE5C48B.toInt()
        val champagneDeep = 0xFFC89B54.toInt()
        val glacierCyan = 0xFF6BC7FF.toInt()
        val iceBright = 0xFF9ADFFF.toInt()
        val cobalt = 0xFF2B57D4.toInt()
        val prismViolet = 0xFF6B5CE7.toInt()
        val ivory = 0xFFF6F2E9.toInt()
        val subInk = 0xFFA8B5CA.toInt()
        val mutedInk = 0xFF6F7E98.toInt()

        val serifBold = Typeface.create(Typeface.SERIF, Typeface.BOLD)
        val serifRegular = Typeface.create(Typeface.SERIF, Typeface.NORMAL)
        val monoBold = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
        val monoRegular = Typeface.create(Typeface.MONOSPACE, Typeface.NORMAL)
        val sansRegular = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)

        val marginX = 64f
        val contentRight = w - marginX
        val contentW = contentRight - marginX

        // Deep Velvet Obsidian Canvas + Soft Chapter-Flowing Ambient Washes
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                0f,
                0f,
                0f,
                h,
                intArrayOf(obsidian, obsidianDeep, obsidian),
                null,
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawRect(0f, 0f, w, h, bgPaint)

        fun drawAmbientWash(cx: Float, cy: Float, radius: Float, color: Int, alpha: Int) {
            val safeR = radius.coerceAtLeast(1f)
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = RadialGradient(
                    cx,
                    cy,
                    safeR,
                    withAlpha(color, alpha),
                    Color.TRANSPARENT,
                    Shader.TileMode.CLAMP
                )
            }
            canvas.drawCircle(cx, cy, safeR, p)
        }

        drawAmbientWash(w * 0.16f, 260f, 580f, glacierCyan, 30)
        drawAmbientWash(w * 0.86f, 420f, 540f, champagne, 30)
        drawAmbientWash(w * 0.50f, h * 0.44f, 680f, cobalt, 26)
        drawAmbientWash(w * 0.22f, h * 0.72f, 560f, prismViolet, 20)
        drawAmbientWash(w * 0.50f, h - 220f, 620f, champagneDeep, 24)

        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

        fun drawAnnualChapterIndex(yTop: Float, idx: String, english: String) {
            val idxPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(champagne, 62)
                textSize = 48f
                typeface = serifBold
            }
            canvas.drawText(idx, marginX, yTop + 38f, idxPaint)
            val idxW = idxPaint.measureText(idx)
            fillPaint.color = withAlpha(champagne, 115)
            canvas.drawRect(marginX + idxW + 18f, yTop + 22f, marginX + idxW + 52f, yTop + 23.5f, fillPaint)
            val enPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(champagne, 232)
                textSize = 18f
                typeface = monoBold
                letterSpacing = 0.22f
            }
            canvas.drawText(english, marginX + idxW + 68f, yTop + 29f, enPaint)
        }

        // ── CHAPTER 0 — FRAMELESS ALBUM-AURA OPENING STAGE (ZERO TOP PILL!) ──
        var y = 36f
        val watermarkPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ivory, 16)
            textSize = 200f
            typeface = serifBold
            textAlign = Paint.Align.CENTER
            letterSpacing = 0.06f
        }
        canvas.drawText("${report.year}", w / 2f, y + 148f, watermarkPaint)

        val replayKickerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(champagne, 235)
            textSize = 22f
            typeface = monoRegular
            letterSpacing = 0.28f
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText("${report.year}  ·  ANNUAL REPLAY", w / 2f, y + 92f, replayKickerPaint)
        y += 146f

        // Centerpiece: Large 296x296 Frameless #1 Cover + Sleek Dark Vinyl gliding right
        val coverSize = 296f
        val coverLeft = w / 2f - 208f
        val coverTop = y
        val vinylCx = coverLeft + coverSize + 14f
        val vinylCy = coverTop + coverSize / 2f
        val vinylR = 138f

        drawAmbientWash(w / 2f, vinylCy, 280f, champagne, 56)
        fillPaint.color = 0xFF0A0D16.toInt()
        canvas.drawCircle(vinylCx, vinylCy, vinylR, fillPaint)
        strokePaint.apply {
            shader = LinearGradient(
                vinylCx - vinylR,
                vinylCy - vinylR,
                vinylCx + vinylR,
                vinylCy + vinylR,
                withAlpha(champagneBright, 120),
                withAlpha(iceBright, 84),
                Shader.TileMode.CLAMP
            )
            strokeWidth = 2.2f
        }
        canvas.drawCircle(vinylCx, vinylCy, vinylR, strokePaint)
        strokePaint.shader = null
        floatArrayOf(0.84f, 0.72f, 0.60f, 0.48f).forEachIndexed { idx, factor ->
            strokePaint.color = if (idx % 2 == 0) withAlpha(champagne, 46) else withAlpha(Color.WHITE, 22)
            strokePaint.strokeWidth = 1.4f
            canvas.drawCircle(vinylCx, vinylCy, vinylR * factor, strokePaint)
        }
        fillPaint.shader = LinearGradient(
            vinylCx - 42f,
            vinylCy - 42f,
            vinylCx + 42f,
            vinylCy + 42f,
            champagneBright,
            champagneDeep,
            Shader.TileMode.CLAMP
        )
        canvas.drawCircle(vinylCx, vinylCy, 42f, fillPaint)
        fillPaint.shader = null
        fillPaint.color = obsidian
        canvas.drawCircle(vinylCx, vinylCy, 10f, fillPaint)

        val coverRect = RectF(coverLeft, coverTop, coverLeft + coverSize, coverTop + coverSize)
        val leadTrack = report.topTracks.firstOrNull()?.track
        drawPosterCoverBitmap(
            canvas = canvas,
            rect = coverRect,
            bmp = leadTrack?.coverUrl?.let { coverBitmaps[it] },
            cornerRadius = 24f,
            fallbackBg = obsidianDeep,
            fallbackAccent = champagne
        )
        strokePaint.apply {
            color = withAlpha(champagneBright, 115)
            strokeWidth = 1.8f
        }
        canvas.drawRoundRect(coverRect, 24f, 24f, strokePaint)
        y += coverSize + 36f

        // Oversized Metallic-Gradient Duration + Poetic Time Metaphor
        val (heroNum, heroUnit) = formatHeroDurationNumberAndUnit(report.totalListenedMs)
        val heroText = "$heroNum $heroUnit"
        val heroNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = if (heroNum.length >= 5) 86f else 108f
            typeface = serifBold
            textAlign = Paint.Align.CENTER
            shader = LinearGradient(
                w * 0.24f,
                y,
                w * 0.76f,
                y + 100f,
                intArrayOf(champagneBright, champagne, iceBright),
                null,
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawText(heroText, w / 2f, y + 84f, heroNumPaint)

        val metaphorPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = subInk
            textSize = 24f
            typeface = serifRegular
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(annualPoeticTimeMetaphor(report.totalListenedMs), w / 2f, y + 128f, metaphorPaint)
        y += 164f

        // Frameless 4-Column Typographic KPI Ledger (NO box — crisp 1.2px hairlines only!)
        drawAnnualFramelessLedger(
            canvas = canvas,
            left = marginX,
            right = contentRight,
            top = y,
            items = listOf(
                Triple("${report.totalPlayCount}", "累计播放", ivory),
                Triple("${report.uniqueTrackCount}", "年度曲目", ivory),
                Triple("${report.uniqueArtistCount}", "相遇歌手", ivory),
                Triple("${report.activeDays}", "活跃天数", ivory)
            ),
            champagne = champagne,
            mutedInk = mutedInk,
            serifBold = serifBold,
            sansRegular = sansRegular
        )
        y += 104f + 56f

        // ── CHAPTER 01 — FRAMELESS ANNUAL ARCHETYPE (ZERO CARD BOX, ZERO OVAL PILLS) ──
        drawAnnualChapterIndex(y, "01", "ANNUAL ARCHETYPE")
        y += 46f

        val personaTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ivory
            textSize = 56f
            typeface = serifBold
        }
        canvas.drawText(ellipsize(report.persona.title, personaTitlePaint, contentW), marginX, y + 54f, personaTitlePaint)
        y += 72f

        val personaSubPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(champagne, 236)
            textSize = 25f
            typeface = serifRegular
        }
        drawWrappedText(
            canvas = canvas,
            text = report.persona.subtitle,
            paint = personaSubPaint,
            left = marginX,
            top = y,
            width = contentW.toInt(),
            alignment = Layout.Alignment.ALIGN_NORMAL,
            lineSpacingMult = 1.45f,
            maxLines = 2
        )
        y += 72f

        // 4–6 Minimalist Editorial Slash Tags (／ tag + thin bottom hairline)
        val slashPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = champagne
            textSize = 24f
            typeface = serifBold
        }
        val tagTxtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ivory, 228)
            textSize = 24f
            typeface = serifRegular
        }
        var tx = marginX
        var ty = y
        report.persona.tags.take(6).forEach { tag ->
            val slashW = slashPaint.measureText("／ ")
            val textW = tagTxtPaint.measureText(tag)
            val totalW = slashW + textW
            if (tx + totalW > contentRight && tx > marginX + 1f) {
                tx = marginX
                ty += 54f
            }
            canvas.drawText("／", tx, ty + 24f, slashPaint)
            canvas.drawText(tag, tx + slashW, ty + 24f, tagTxtPaint)
            fillPaint.color = withAlpha(champagne, 76)
            canvas.drawRect(tx, ty + 35f, tx + 64f.coerceAtMost(totalW), ty + 36.5f, fillPaint)
            tx += totalW + 34f
        }
        val tagRowsH = if (report.persona.tags.size > 3) 114f else 60f
        y += tagRowsH + 58f

        // ── CHAPTER 02 — FRAMELESS 12-MONTH PANORAMIC SKYLINE ──
        drawAnnualChapterIndex(y, "02", "TWELVE MONTHS")
        y += 46f

        val sectionTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ivory
            textSize = 46f
            typeface = serifBold
        }
        canvas.drawText("年度十二月声景", marginX, y + 44f, sectionTitlePaint)
        y += 58f

        // Dedicated clean subtitle line on its own row (ZERO horizontal collision!)
        val months = List(12) { report.monthlyMinutes.getOrElse(it) { 0 } }
        val peakMonth = report.peakMonth
        val peakMins = peakMonth?.takeIf { it in 1..12 }?.let { months[it - 1] } ?: 0
        val subLinePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = subInk
            textSize = 24f
            typeface = serifRegular
        }
        val goldHighlightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = champagneBright
            textSize = 24f
            typeface = serifBold
        }
        if (peakMonth != null && peakMins > 0) {
            val p1 = "高光时刻落在 "
            val p2 = "$peakMonth 月"
            val p3 = " · 累计聆听 $peakMins 分钟"
            var sx = marginX
            canvas.drawText(p1, sx, y + 26f, subLinePaint)
            sx += subLinePaint.measureText(p1)
            canvas.drawText(p2, sx, y + 26f, goldHighlightPaint)
            sx += goldHighlightPaint.measureText(p2)
            canvas.drawText(p3, sx, y + 26f, subLinePaint)
        } else {
            canvas.drawText("十二月声景轨迹 · 等待你的年度高光月份", marginX, y + 26f, subLinePaint)
        }
        y += 42f

        // Full-width Edge-to-Edge 12-Month Skyline (full content width, unit cue cleanly below 1..12)
        val maxM = (months.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()
        val chartLeft = marginX
        val chartRight = contentRight
        val chartBaseY = y + 212f
        val mSlotW = (chartRight - chartLeft) / 12f
        val mBarW = mSlotW * 0.50f
        val mLblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = 19f
            typeface = monoRegular
            textAlign = Paint.Align.CENTER
        }
        val peakMinPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = champagneBright
            textSize = 18f
            typeface = monoBold
            textAlign = Paint.Align.CENTER
        }
        for (m in 1..12) {
            val mins = months[m - 1]
            val isPeak = m == peakMonth && mins > 0
            val cx = chartLeft + mSlotW * (m - 1) + mSlotW / 2f
            val left = cx - mBarW / 2f
            val barH = if (mins > 0) ((mins / maxM) * 158f).coerceIn(22f, 158f) else 9f
            val barRect = RectF(left, chartBaseY - barH, left + mBarW, chartBaseY)
            when {
                isPeak -> {
                    fillPaint.shader = LinearGradient(cx, barRect.top, cx, barRect.bottom, champagneBright, champagneDeep, Shader.TileMode.CLAMP)
                    canvas.drawRoundRect(barRect, 5f, 5f, fillPaint)
                    fillPaint.shader = null
                    drawAmbientWash(cx, barRect.top - 12f, 20f, champagneBright, 165)
                    fillPaint.color = champagneBright
                    canvas.drawCircle(cx, barRect.top - 12f, 4.2f, fillPaint)
                    val peakStr = formatQuarterMinutesLabel(mins)
                    val halfLblW = peakMinPaint.measureText(peakStr) / 2f
                    val clampedCx = cx.coerceIn(chartLeft + halfLblW, chartRight - halfLblW)
                    canvas.drawText(peakStr, clampedCx, barRect.top - 26f, peakMinPaint)
                }
                mins > 0 -> {
                    fillPaint.shader = LinearGradient(cx, barRect.top, cx, barRect.bottom, glacierCyan, cobalt, Shader.TileMode.CLAMP)
                    canvas.drawRoundRect(barRect, 5f, 5f, fillPaint)
                    fillPaint.shader = null
                }
                else -> {
                    fillPaint.color = withAlpha(Color.WHITE, 34)
                    canvas.drawRoundRect(barRect, 3f, 3f, fillPaint)
                }
            }
            mLblPaint.color = if (isPeak) champagneBright else mutedInk
            mLblPaint.typeface = if (isPeak) monoBold else monoRegular
            canvas.drawText("$m", cx, chartBaseY + 26f, mLblPaint)
        }
        fillPaint.color = withAlpha(Color.WHITE, 38)
        canvas.drawRect(chartLeft, chartBaseY, contentRight, chartBaseY + 1.4f, fillPaint)
        val unitCuePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(mutedInk, 195)
            textSize = 17f
            typeface = sansRegular
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText("月", contentRight, chartBaseY + 48f, unitCuePaint)
        y += 264f

        // Frameless 4-Season Horizontal Ledger (春 / 夏 / 秋 / 冬)
        val quarters = List(4) { report.quarterlyMinutes.getOrElse(it) { 0 } }
        val maxQ = quarters.maxOrNull() ?: 0
        val seasonNames = listOf("春", "夏", "秋", "冬")
        drawAnnualFramelessLedger(
            canvas = canvas,
            left = marginX,
            right = contentRight,
            top = y,
            items = quarters.mapIndexed { idx, qMins ->
                val isLead = qMins > 0 && qMins == maxQ
                Triple(
                    formatQuarterMinutesLabel(qMins),
                    seasonNames[idx],
                    if (isLead) champagneBright else subInk
                )
            },
            champagne = withAlpha(Color.WHITE, 75),
            mutedInk = mutedInk,
            serifBold = serifBold,
            sansRegular = serifRegular,
            compactHeight = 88f
        )
        y += 98f

        // Whisper-thin multi-platform segmented ribbon + rhythm metadata
        val hasPlatformOrMeta = report.platformShares.isNotEmpty() || report.peakHourLabel != null || report.longestStreakDays > 0
        if (hasPlatformOrMeta) {
            val segColors = listOf(glacierCyan, champagne, cobalt, prismViolet, withAlpha(ivory, 185))
            if (report.platformShares.isNotEmpty()) {
                val shares = report.platformShares.take(5)
                val ratioSum = shares.sumOf { it.ratio.coerceAtLeast(0.05f).toDouble() }.toFloat().coerceAtLeast(0.01f)
                var sx = marginX
                val gap = 4f
                val availW = (contentW - gap * (shares.size - 1).coerceAtLeast(0)).coerceAtLeast(10f)
                shares.forEachIndexed { idx, share ->
                    val segW = availW * (share.ratio.coerceAtLeast(0.05f) / ratioSum)
                    fillPaint.color = segColors[idx % segColors.size]
                    canvas.drawRoundRect(RectF(sx, y + 6f, sx + segW, y + 13f), 3f, 3f, fillPaint)
                    sx += segW + gap
                }

                val legPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = subInk
                    textSize = 19f
                    typeface = sansRegular
                }
                var lx = marginX
                report.platformShares.take(3).forEachIndexed { idx, share ->
                    fillPaint.color = segColors[idx % segColors.size]
                    canvas.drawCircle(lx + 6f, y + 36f, 5f, fillPaint)
                    val legText = "${share.label} ${(share.ratio * 100).toInt()}%"
                    canvas.drawText(legText, lx + 18f, y + 43f, legPaint)
                    lx += legPaint.measureText(legText) + 42f
                }
            }

            val metaBits = buildList {
                report.peakHourLabel?.let { add("高峰节律 · $it") }
                if (report.longestStreakDays > 0) add("最长连听 ${report.longestStreakDays} 天")
            }
            if (metaBits.isNotEmpty()) {
                val metaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = mutedInk
                    textSize = 19f
                    typeface = monoRegular
                }
                canvas.drawText(metaBits.joinToString("   ·   "), marginX, y + 74f, metaPaint)
            }
            y += 84f
        }
        y += 58f

        // ── CHAPTER 03 — SONG OF THE YEAR #01 MAGAZINE SPREAD & FRAMELESS TOP 5 ──
        val tracks = report.topTracks.take(5)
        if (tracks.isNotEmpty()) {
            drawAnnualChapterIndex(y, "03", "SONG OF THE YEAR")
            y += 46f
            canvas.drawText("年度之歌", marginX, y + 44f, sectionTitlePaint)
            y += 58f

            val s1 = tracks[0]
            val spreadTop = y
            val wm01Paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(champagne, 30)
                textSize = 112f
                typeface = serifBold
                textAlign = Paint.Align.RIGHT
            }
            canvas.drawText("#01", contentRight, spreadTop + 92f, wm01Paint)

            val c1Size = 196f
            val c1Rect = RectF(marginX, spreadTop, marginX + c1Size, spreadTop + c1Size)
            drawPosterCoverBitmap(
                canvas = canvas,
                rect = c1Rect,
                bmp = s1.track.coverUrl?.let { coverBitmaps[it] },
                cornerRadius = 18f,
                fallbackBg = obsidianDeep,
                fallbackAccent = champagne
            )
            strokePaint.apply {
                color = withAlpha(champagne, 110)
                strokeWidth = 1.6f
            }
            canvas.drawRoundRect(c1Rect, 18f, 18f, strokePaint)

            val s1Left = c1Rect.right + 28f
            val s1MaxW = (contentRight - s1Left).coerceAtLeast(220f)
            val s1TitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ivory
                textSize = 38f
                typeface = serifBold
            }
            val s1ArtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = subInk
                textSize = 24f
                typeface = sansRegular
            }
            val s1MetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = champagne
                textSize = 22f
                typeface = serifRegular
            }
            drawWrappedText(
                canvas = canvas,
                text = s1.track.title,
                paint = s1TitlePaint,
                left = s1Left,
                top = spreadTop + 20f,
                width = s1MaxW.toInt(),
                alignment = Layout.Alignment.ALIGN_NORMAL,
                lineSpacingMult = 1.22f,
                maxLines = 2
            )
            canvas.drawText(ellipsize(s1.track.artist, s1ArtPaint, s1MaxW), s1Left, spreadTop + 136f, s1ArtPaint)
            canvas.drawText(
                ellipsize("这一年循环 ${s1.playCount} 次 · 陪伴你 ${formatMonthlyDurationCn(s1.listenedMs)}", s1MetaPaint, s1MaxW),
                s1Left,
                spreadTop + 174f,
                s1MetaPaint
            )
            y += 220f

            // Ranks #02–#05 Frameless Rows separated ONLY by 1px hairlines
            val maxT = s1.listenedMs.coerceAtLeast(1L)
            val rNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = champagne
                textSize = 24f
                typeface = monoBold
            }
            val rTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ivory
                textSize = 26f
                typeface = serifBold
            }
            val rArtPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = subInk
                textSize = 20f
                typeface = sansRegular
            }
            val rRightPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = subInk
                textSize = 21f
                typeface = serifRegular
                textAlign = Paint.Align.RIGHT
            }
            tracks.drop(1).forEachIndexed { idx, stat ->
                fillPaint.color = withAlpha(Color.WHITE, 28)
                canvas.drawRect(marginX, y, contentRight, y + 1.2f, fillPaint)
                canvas.drawText(String.format(Locale.US, "%02d", idx + 2), marginX, y + 60f, rNumPaint)
                val tr = RectF(marginX + 54f, y + 16f, marginX + 134f, y + 96f)
                drawPosterCoverBitmap(canvas, tr, stat.track.coverUrl?.let { coverBitmaps[it] }, 12f, obsidianDeep, glacierCyan)
                val rightLbl = if (stat.completedPlayCount > 0) "完播 ${stat.completedPlayCount} 次" else formatMonthlyDurationCn(stat.listenedMs)
                canvas.drawText(rightLbl, contentRight, y + 56f, rRightPaint)
                val txtLeft = tr.right + 22f
                val maxTextW = (contentRight - 168f - txtLeft).coerceAtLeast(220f)
                canvas.drawText(ellipsize(stat.track.title, rTitlePaint, maxTextW), txtLeft, y + 44f, rTitlePaint)
                canvas.drawText(ellipsize(stat.track.artist, rArtPaint, maxTextW), txtLeft, y + 72f, rArtPaint)

                val barMaxRight = contentRight - 164f
                val ratio = (stat.listenedMs.toFloat() / maxT.toFloat()).coerceIn(0.10f, 1f)
                fillPaint.color = withAlpha(Color.WHITE, 22)
                canvas.drawRect(txtLeft, y + 86f, barMaxRight, y + 90f, fillPaint)
                fillPaint.shader = LinearGradient(txtLeft, y + 86f, barMaxRight, y + 90f, glacierCyan, champagne, Shader.TileMode.CLAMP)
                canvas.drawRect(txtLeft, y + 86f, txtLeft + (barMaxRight - txtLeft) * ratio, y + 90f, fillPaint)
                fillPaint.shader = null
                y += 108f
            }
            y += 58f
        }

        // ── CHAPTER 04 — ARTIST OF THE YEAR PORTRAIT & FRAMELESS TOP 5 ──
        val artists = report.topArtists.take(5)
        if (artists.isNotEmpty()) {
            val leadArtist = artists[0]
            val artistRunners = artists.drop(1)
            val totalArtMs = report.topArtists.sumOf { it.listenedMs }
                .coerceAtLeast(report.totalListenedMs)
                .coerceAtLeast(1L)
            val leadPct = (leadArtist.listenedMs.toFloat() / totalArtMs.toFloat() * 100f).coerceIn(0f, 100f)

            drawAnnualChapterIndex(y, "04", "ARTIST OF THE YEAR")
            y += 46f
            canvas.drawText("年度挚爱歌手", marginX, y + 44f, sectionTitlePaint)
            y += 58f

            // Circular #01 artist cover + single crisp champagne orbit ring
            val avCx = marginX + 76f
            val avCy = y + 76f
            strokePaint.apply {
                color = withAlpha(champagne, 185)
                strokeWidth = 2f
                shader = null
            }
            canvas.drawCircle(avCx, avCy, 74f, strokePaint)
            val avRect = RectF(avCx - 66f, avCy - 66f, avCx + 66f, avCy + 66f)
            drawPosterCoverBitmap(canvas, avRect, leadArtist.coverUrl?.let { coverBitmaps[it] }, 66f, obsidianDeep, champagne)

            val artLeft = marginX + 184f
            val artMaxW = (contentRight - artLeft).coerceAtLeast(220f)
            val aNamePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ivory
                textSize = 48f
                typeface = serifBold
            }
            canvas.drawText(ellipsize(leadArtist.name, aNamePaint, artMaxW), artLeft, y + 54f, aNamePaint)

            val repLine = buildString {
                append(String.format(Locale.US, "占年度聆听 %.1f%%", leadPct))
                if (leadArtist.topTrackTitle.isNotBlank()) {
                    append(" · 代表伴听《${leadArtist.topTrackTitle}》")
                }
            }
            val aRepPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = champagneBright
                textSize = 23f
                typeface = serifRegular
            }
            canvas.drawText(ellipsize(repLine, aRepPaint, artMaxW), artLeft, y + 96f, aRepPaint)

            val aMetaPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = mutedInk
                textSize = 20f
                typeface = monoRegular
            }
            canvas.drawText(
                ellipsize("${leadArtist.distinctTracks} 首作品 · 播放 ${leadArtist.playCount} 次 · ${formatMonthlyDurationCn(leadArtist.listenedMs)}", aMetaPaint, artMaxW),
                artLeft,
                y + 132f,
                aMetaPaint
            )
            y += 174f

            // Ranks #02–#05 Frameless Rows
            val rNumPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = champagne
                textSize = 22f
                typeface = monoBold
            }
            val rNamePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ivory
                textSize = 25f
                typeface = serifBold
            }
            val rStatPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = subInk
                textSize = 20f
                typeface = monoRegular
                textAlign = Paint.Align.RIGHT
            }
            val leadArtMs = leadArtist.listenedMs.coerceAtLeast(1L)
            artistRunners.forEachIndexed { idx, artist ->
                fillPaint.color = withAlpha(Color.WHITE, 28)
                canvas.drawRect(marginX, y, contentRight, y + 1.2f, fillPaint)
                canvas.drawText(String.format(Locale.US, "%02d", idx + 2), marginX, y + 50f, rNumPaint)
                val cr = RectF(marginX + 52f, y + 14f, marginX + 112f, y + 74f)
                drawPosterCoverBitmap(canvas, cr, artist.coverUrl?.let { coverBitmaps[it] }, 30f, obsidianDeep, champagne)
                val nameLeft = cr.right + 20f
                val statStr = "${artist.playCount} 次 · ${formatMonthlyCompactDurationEn(artist.listenedMs)}"
                canvas.drawText(statStr, contentRight, y + 44f, rStatPaint)
                val statW = rStatPaint.measureText(statStr)
                canvas.drawText(
                    ellipsize(artist.name, rNamePaint, (contentRight - nameLeft - statW - 24f).coerceAtLeast(180f)),
                    nameLeft,
                    y + 44f,
                    rNamePaint
                )
                val ratio = (artist.listenedMs.toFloat() / leadArtMs.toFloat()).coerceIn(0.12f, 1f)
                fillPaint.color = withAlpha(Color.WHITE, 22)
                canvas.drawRect(nameLeft, y + 62f, contentRight, y + 65.5f, fillPaint)
                fillPaint.shader = LinearGradient(nameLeft, y + 62f, contentRight, y + 65.5f, champagne, glacierCyan, Shader.TileMode.CLAMP)
                canvas.drawRect(nameLeft, y + 62f, nameLeft + (contentRight - nameLeft) * ratio, y + 65.5f, fillPaint)
                fillPaint.shader = null
                y += 86f
            }
            y += 58f
        }

        // ── CHAPTER 05 — MIDNIGHT SOUL SONG & FRAMELESS ARCHIVE LEDGER ──
        report.lateNightTrack?.let { late ->
            drawAnnualChapterIndex(y, "05", "MIDNIGHT ECHO")
            drawAmbientWash(contentRight - 90f, y + 120f, 240f, glacierCyan, 36)
            fillPaint.color = withAlpha(iceBright, 150)
            listOf(
                contentRight - 140f to y + 36f to 3.2f,
                contentRight - 72f to y + 60f to 2.4f,
                contentRight - 24f to y + 38f to 3.5f,
                contentRight - 200f to y + 46f to 2.0f
            ).forEach { (pt, r) ->
                canvas.drawCircle(pt.first, pt.second, r, fillPaint)
            }

            val mTop = y + 64f
            val mCover = RectF(marginX, mTop, marginX + 112f, mTop + 112f)
            drawPosterCoverBitmap(canvas, mCover, late.track.coverUrl?.let { coverBitmaps[it] }, 16f, obsidianDeep, glacierCyan)
            strokePaint.apply {
                color = withAlpha(glacierCyan, 125)
                strokeWidth = 1.6f
            }
            canvas.drawRoundRect(mCover, 16f, 16f, strokePaint)

            val mLeft = mCover.right + 24f
            val mMaxW = (contentRight - mLeft).coerceAtLeast(220f)
            val mKickerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = iceBright
                textSize = 20f
                typeface = serifRegular
            }
            val mTitlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ivory
                textSize = 32f
                typeface = serifBold
            }
            val mSubPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = subInk
                textSize = 22f
                typeface = sansRegular
            }
            canvas.drawText("☾ 深夜灵魂曲", mLeft, mTop + 26f, mKickerPaint)
            canvas.drawText(ellipsize(late.track.title, mTitlePaint, mMaxW), mLeft, mTop + 68f, mTitlePaint)
            canvas.drawText(
                ellipsize("${late.track.artist} · 深夜伴听 ${late.playCount} 次", mSubPaint, mMaxW),
                mLeft,
                mTop + 102f,
                mSubPaint
            )
            y += 208f
        }

        // Frameless 4-Column Archive Ledger
        val archKickerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(champagne, 215)
            textSize = 18f
            typeface = monoRegular
            letterSpacing = 0.16f
        }
        canvas.drawText("ARCHIVE LEDGER  ·  年度曲库典藏", marginX, y + 22f, archKickerPaint)
        drawAnnualFramelessLedger(
            canvas = canvas,
            left = marginX,
            right = contentRight,
            top = y + 40f,
            items = listOf(
                Triple("${report.favoritesCount}", "红心收藏", champagneBright),
                Triple("${report.playlistsCount}", "自建歌单", ivory),
                Triple("${report.totalPlaylistTracksCount}", "歌单曲目", ivory),
                Triple("${report.downloadsCount}", "离线典藏", iceBright)
            ),
            champagne = champagne,
            mutedInk = mutedInk,
            serifBold = serifBold,
            sansRegular = sansRegular
        )
        y += 148f + 58f

        // ── CHAPTER 06 — DEDICATED ANNUAL POETIC EPILOGUE & SIGNATURE FOOTER ──
        fillPaint.color = withAlpha(champagne, 145)
        canvas.drawRect(w / 2f - 44f, y, w / 2f + 44f, y + 1.8f, fillPaint)

        val epiloguePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(ivory, 240)
            textSize = 29f
            typeface = serifRegular
        }
        val quoteH = drawWrappedText(
            canvas = canvas,
            text = poeticClosingLineFor(report),
            paint = epiloguePaint,
            left = marginX + 24f,
            top = y + 26f,
            width = (contentW - 48f).toInt(),
            alignment = Layout.Alignment.ALIGN_CENTER,
            lineSpacingMult = 1.48f,
            maxLines = 3
        )
        val afterQuoteY = y + 26f + quoteH + 24f
        fillPaint.color = withAlpha(champagne, 145)
        canvas.drawRect(w / 2f - 44f, afterQuoteY, w / 2f + 44f, afterQuoteY + 1.8f, fillPaint)

        val footerLineY = (h - QR_FOOTER_TOTAL_HEIGHT).coerceAtLeast(afterQuoteY + 34f)
        val footerLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                marginX,
                footerLineY,
                contentRight,
                footerLineY,
                intArrayOf(Color.TRANSPARENT, withAlpha(champagne, 175), Color.TRANSPARENT),
                floatArrayOf(0f, 0.5f, 1f),
                Shader.TileMode.CLAMP
            )
            strokeWidth = 1.6f
        }
        canvas.drawLine(marginX, footerLineY, contentRight, footerLineY, footerLinePaint)

        drawProjectQrShowcaseFooter(
            canvas = canvas,
            left = marginX,
            right = contentRight,
            topY = footerLineY + 22f,
            editionStamp = "LX PURE ANNUAL REPLAY  ·  ${report.year}",
            titleColor = ivory,
            taglineColor = subInk,
            urlColor = champagneBright,
            stampColor = mutedInk,
            qrBorderColor = withAlpha(champagne, 185),
            qrBorderStrokeWidth = 1.6f,
            qrCornerRadius = 10f,
            titleTypeface = serifBold,
            bodyTypeface = sansRegular,
            monoBold = monoBold,
            monoRegular = monoRegular
        )
    }

    /**
     * Renders the design-integrated Project Showcase & Scannable Download QR Colophon Footer
     * at the bottom of ALL 3 exported long posters (strictly on posters, never on-screen).
     */
    private fun drawProjectQrShowcaseFooter(
        canvas: Canvas,
        left: Float,
        right: Float,
        topY: Float,
        editionStamp: String,
        titleColor: Int,
        taglineColor: Int,
        urlColor: Int,
        stampColor: Int,
        qrBorderColor: Int,
        qrBorderStrokeWidth: Float,
        qrCornerRadius: Float,
        titleTypeface: Typeface,
        bodyTypeface: Typeface,
        monoBold: Typeface,
        monoRegular: Typeface
    ) {
        val qr = cachedDownloadQrMatrix
        // Version 4 is 33x33 modules; 4px exact integer modules = 132px + 16px (4-module ISO quiet zone) each side = 164px
        val modulePx = (132 / qr.size).coerceAtLeast(1)
        val qrDrawPx = modulePx * qr.size
        val quietMargin = (modulePx * 4).toFloat()
        val qrBoxSize = qrDrawPx + quietMargin * 2f

        val qrBoxLeft = right - qrBoxSize
        val qrBoxRect = RectF(qrBoxLeft, topY, right, topY + qrBoxSize)

        // Pure white ISO 4-module quiet-zone container
        canvas.drawRoundRect(
            qrBoxRect,
            qrCornerRadius,
            qrCornerRadius,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
        )

        // Razor-sharp integer-aligned black QR modules (anti-alias OFF so zero blur!)
        val modulePaint = Paint().apply {
            isAntiAlias = false
            color = 0xFF0A0C10.toInt()
            style = Paint.Style.FILL
        }
        val qrOriginX = (qrBoxLeft + (qrBoxSize - qrDrawPx) / 2f).toInt()
        val qrOriginY = (topY + (qrBoxSize - qrDrawPx) / 2f).toInt()
        for (my in 0 until qr.size) {
            val py = (qrOriginY + my * modulePx).toFloat()
            for (mx in 0 until qr.size) {
                if (qr.isDark(mx, my)) {
                    val px = (qrOriginX + mx * modulePx).toFloat()
                    canvas.drawRect(px, py, px + modulePx, py + modulePx, modulePaint)
                }
            }
        }

        // Subtle edition-matched outer hairline around QR container
        canvas.drawRoundRect(
            qrBoxRect,
            qrCornerRadius,
            qrCornerRadius,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = qrBorderColor
                style = Paint.Style.STROKE
                strokeWidth = qrBorderStrokeWidth
            }
        )

        // Centered tiny caption under QR
        val qrCapPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = stampColor
            textSize = 18f
            typeface = bodyTypeface
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(PROJECT_QR_CAPTION, qrBoxRect.centerX(), qrBoxRect.bottom + 24f, qrCapPaint)

        // Left column: Brand Title + Tagline + Download URL + Edition/Date Stamp
        val leftMaxW = (qrBoxLeft - left - 28f).coerceAtLeast(240f)
        val brandPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = titleColor
            textSize = 31f
            typeface = titleTypeface
        }
        val tagPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = taglineColor
            textSize = 20f
            typeface = bodyTypeface
        }
        val urlPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = urlColor
            textSize = 21f
            typeface = monoBold
            letterSpacing = 0.02f
        }
        val stampPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = stampColor
            textSize = 18f
            typeface = monoRegular
            letterSpacing = 0.06f
        }

        canvas.drawText(ellipsize(PROJECT_BRAND_TITLE, brandPaint, leftMaxW), left, topY + 38f, brandPaint)
        canvas.drawText(ellipsize(PROJECT_TAGLINE, tagPaint, leftMaxW), left, topY + 76f, tagPaint)
        canvas.drawText(ellipsize(PROJECT_DOWNLOAD_DISPLAY_URL, urlPaint, leftMaxW), left, topY + 118f, urlPaint)
        canvas.drawText(ellipsize(editionStamp, stampPaint, leftMaxW), left, topY + 156f, stampPaint)
    }

    private fun drawAnnualFramelessLedger(
        canvas: Canvas,
        left: Float,
        right: Float,
        top: Float,
        items: List<Triple<String, String, Int>>,
        champagne: Int,
        mutedInk: Int,
        serifBold: Typeface,
        sansRegular: Typeface,
        compactHeight: Float = 104f
    ) {
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        fillPaint.color = withAlpha(champagne, 68)
        canvas.drawRect(left, top, right, top + 1.3f, fillPaint)
        canvas.drawRect(left, top + compactHeight - 1.3f, right, top + compactHeight, fillPaint)

        val colW = (right - left) / items.size.coerceAtLeast(1).toFloat()
        val valPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = if (compactHeight < 95f) 28f else 36f
            typeface = serifBold
            textAlign = Paint.Align.CENTER
        }
        val lblPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = mutedInk
            textSize = 19f
            typeface = sansRegular
            textAlign = Paint.Align.CENTER
        }
        items.forEachIndexed { idx, (value, label, color) ->
            val cx = left + colW * idx + colW / 2f
            if (idx > 0) {
                fillPaint.color = withAlpha(Color.WHITE, 30)
                canvas.drawRect(
                    left + colW * idx,
                    top + 24f,
                    left + colW * idx + 1.2f,
                    top + compactHeight - 24f,
                    fillPaint
                )
            }
            valPaint.color = color
            canvas.drawText(value, cx, top + compactHeight * 0.50f, valPaint)
            canvas.drawText(label, cx, top + compactHeight * 0.78f, lblPaint)
        }
    }

    private fun drawWrappedText(
        canvas: Canvas,
        text: String,
        paint: TextPaint,
        left: Float,
        top: Float,
        width: Int,
        alignment: Layout.Alignment,
        lineSpacingMult: Float = 1.35f,
        maxLines: Int = 3
    ): Float {
        val safeW = width.coerceAtLeast(100)
        val layout = StaticLayout.Builder
            .obtain(text, 0, text.length, paint, safeW)
            .setAlignment(alignment)
            .setLineSpacing(0f, lineSpacingMult)
            .setIncludePad(false)
            .setMaxLines(maxLines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()
        canvas.save()
        canvas.translate(left, top)
        layout.draw(canvas)
        canvas.restore()
        return layout.height.toFloat()
    }

    private fun drawPosterCoverBitmap(
        canvas: Canvas,
        rect: RectF,
        bmp: Bitmap?,
        cornerRadius: Float,
        fallbackBg: Int,
        fallbackAccent: Int
    ) {
        val clip = Path().apply { addRoundRect(rect, cornerRadius, cornerRadius, Path.Direction.CW) }
        canvas.save()
        canvas.clipPath(clip)
        if (bmp != null && !bmp.isRecycled) {
            canvas.drawBitmap(
                bmp,
                centerCropRect(bmp.width, bmp.height),
                rect,
                Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            )
        } else {
            canvas.drawRect(rect, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fallbackBg })
            drawConcentricNode(canvas, rect.centerX(), rect.centerY(), (rect.width() * 0.22f).coerceAtLeast(1f), fallbackAccent)
        }
        canvas.restore()
    }

    private fun centerCropRect(srcW: Int, srcH: Int): Rect {
        val size = minOf(srcW, srcH)
        val left = (srcW - size) / 2
        val top = (srcH - size) / 2
        return Rect(left, top, left + size, top + size)
    }

    private fun ellipsize(text: String, paint: TextPaint, maxWidth: Float): String =
        TextUtils.ellipsize(text, paint, maxWidth.coerceAtLeast(60f), TextUtils.TruncateAt.END).toString()

    private fun withAlpha(color: Int, alpha: Int): Int =
        Color.argb(alpha.coerceIn(0, 255), Color.red(color), Color.green(color), Color.blue(color))
}
