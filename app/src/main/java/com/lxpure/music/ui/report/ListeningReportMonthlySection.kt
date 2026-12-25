package com.lxpure.music.ui.report

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lxpure.music.domain.model.ListeningReport
import com.lxpure.music.domain.model.RankedArtistStat
import com.lxpure.music.domain.model.RankedTrackStat
import com.lxpure.music.domain.model.Track
import com.lxpure.music.ui.components.AlbumArtwork
import com.lxpure.music.ui.components.MiniEqualizerIndicator
import java.time.LocalDate
import java.time.YearMonth
import java.util.Locale

internal val MonthlySkyBlue = Color(0xFFB5DAEE)
internal val MonthlyInk = Color(0xFF111318)
internal val MonthlyPitchBlack = Color(0xFF0C0E12)
internal val MonthlyAmber = Color(0xFFF2B84B)
internal val MonthlyAmberBright = Color(0xFFFFDE85)
internal val MonthlyBurntOrange = Color(0xFFDC4B2A)
internal val MonthlyAcidLime = Color(0xFFD6F16D)
internal val MonthlyNewsprint = Color(0xFFF5F3EE)
internal val MonthlyKleinBlue = Color(0xFF1C45B8)

@Composable
internal fun MonthlyEditorialBody(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    isExportingPoster: Boolean,
    onPlayTrack: (Track) -> Unit,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit,
    scrollState: ScrollState = rememberScrollState()
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MonthlyNewsprint)
            .verticalScroll(scrollState)
    ) {
        // Band 1 — Sky-Blue Vinyl Hero (#B5DAEE)
        MonthlySkyBlueHeroBand(report = report)

        // Band 2 — Pitch-Black Circadian Wave (#0C0E12)
        MonthlyCircadianWaveBand(report = report)

        // Band 3 — Acid-Lime Studio Matrix (#D6F16D)
        MonthlyStudioMatrixBand(report = report)

        // Band 4 — Warm Newsprint Paper (#F5F3EE) — HEAVY ROTATION / 常听黑胶
        if (report.topTracks.isNotEmpty()) {
            MonthlyHeavyRotationBand(
                report = report,
                currentTrackId = currentTrackId,
                isPlaying = isPlaying,
                onPlayTrack = onPlayTrack
            )
        }

        // Band 5 — Klein-Cobalt Royal Blue (#1C45B8) — ARTIST BILLING / 偏爱创作者
        if (report.topArtists.isNotEmpty()) {
            MonthlyArtistBillingBand(report = report)
        }

        // Band 6 — Warm Newsprint Paper (#F5F3EE) — STUDIO TELEMETRY / 探索与沉浸 + Export
        MonthlyStudioTelemetryBand(
            report = report,
            currentTrackId = currentTrackId,
            isPlaying = isPlaying,
            isExportingPoster = isExportingPoster,
            onPlayTrack = onPlayTrack,
            onSavePoster = onSavePoster,
            onSharePoster = onSharePoster
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 1 — SKY-BLUE VINYL HERO (#B5DAEE)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlySkyBlueHeroBand(report: ListeningReport) {
    val (heroNum, heroUnitEn) = remember(report.totalListenedMs) {
        formatMonthlyHeroDuration(report.totalListenedMs)
    }
    val heroFontSize = when {
        heroNum.length >= 5 -> 48.sp
        heroNum.length == 4 -> 58.sp
        else -> 72.sp
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlySkyBlue)
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(228.dp)
                .clipToBounds()
        ) {
            // Cropped Dark Grooved Vinyl Record + Metallic Tonearm emerging from top-right edge
            Canvas(modifier = Modifier.fillMaxSize()) {
                if (size.width <= 0f || size.height <= 0f) return@Canvas
                val discRadius = 114.dp.toPx()
                val center = Offset(x = size.width - 14.dp.toPx(), y = 78.dp.toPx())

                // Soft contact shadow under record
                drawCircle(
                    color = MonthlyInk.copy(alpha = 0.16f),
                    radius = discRadius + 5.dp.toPx(),
                    center = Offset(center.x - 4.dp.toPx(), center.y + 6.dp.toPx())
                )

                // Outer black vinyl slab
                drawCircle(
                    color = MonthlyInk,
                    radius = discRadius,
                    center = center
                )

                // Fine concentric analog grooves
                val grooveFactors = floatArrayOf(0.92f, 0.85f, 0.78f, 0.71f, 0.64f, 0.57f, 0.50f)
                grooveFactors.forEachIndexed { idx, factor ->
                    drawCircle(
                        color = Color.White.copy(alpha = if (idx % 2 == 0) 0.14f else 0.08f),
                        radius = discRadius * factor,
                        center = center,
                        style = Stroke(width = 1.dp.toPx())
                    )
                }

                // Specular vinyl light sheen arcs
                drawArc(
                    color = Color.White.copy(alpha = 0.14f),
                    startAngle = 148f,
                    sweepAngle = 42f,
                    useCenter = false,
                    topLeft = Offset(center.x - discRadius * 0.82f, center.y - discRadius * 0.82f),
                    size = Size(discRadius * 1.64f, discRadius * 1.64f),
                    style = Stroke(width = 14.dp.toPx(), cap = StrokeCap.Butt)
                )

                // Burnt-orange center record label (#DC4B2A)
                val labelRadius = discRadius * 0.34f
                drawCircle(
                    color = MonthlyBurntOrange,
                    radius = labelRadius,
                    center = center
                )
                drawCircle(
                    color = MonthlyInk.copy(alpha = 0.55f),
                    radius = labelRadius * 0.82f,
                    center = center,
                    style = Stroke(width = 1.dp.toPx())
                )
                // Center spindle hole
                drawCircle(
                    color = MonthlySkyBlue,
                    radius = 5.5.dp.toPx(),
                    center = center
                )
                drawCircle(
                    color = MonthlyInk,
                    radius = 5.5.dp.toPx(),
                    center = center,
                    style = Stroke(width = 1.4.dp.toPx())
                )

                // Metallic tonearm resting onto vinyl grooves from upper-right pivot
                val pivot = Offset(x = size.width - 26.dp.toPx(), y = 18.dp.toPx())
                val elbow = Offset(x = size.width - 42.dp.toPx(), y = 108.dp.toPx())
                val needle = Offset(x = size.width - 78.dp.toPx(), y = 154.dp.toPx())

                // Tonearm drop shadow
                val shadowPath = Path().apply {
                    moveTo(pivot.x + 2.dp.toPx(), pivot.y + 4.dp.toPx())
                    lineTo(elbow.x + 2.dp.toPx(), elbow.y + 4.dp.toPx())
                    lineTo(needle.x + 2.dp.toPx(), needle.y + 4.dp.toPx())
                }
                drawPath(
                    path = shadowPath,
                    color = MonthlyInk.copy(alpha = 0.25f),
                    style = Stroke(width = 5.dp.toPx(), cap = StrokeCap.Round)
                )

                // Brushed silver tubular arm
                val armPath = Path().apply {
                    moveTo(pivot.x, pivot.y)
                    lineTo(elbow.x, elbow.y)
                    lineTo(needle.x, needle.y)
                }
                drawPath(
                    path = armPath,
                    color = Color(0xFFD6DEE6),
                    style = Stroke(width = 4.2.dp.toPx(), cap = StrokeCap.Round)
                )
                drawPath(
                    path = armPath,
                    color = Color(0xFF7B8794),
                    style = Stroke(width = 1.2.dp.toPx(), cap = StrokeCap.Round)
                )

                // Pivot gimbal ring
                drawCircle(color = Color(0xFF2B313C), radius = 12.dp.toPx(), center = pivot)
                drawCircle(color = Color(0xFFD6DEE6), radius = 6.dp.toPx(), center = pivot)

                // Headshell cartridge touching record
                drawLine(
                    color = Color(0xFF232830),
                    start = Offset(needle.x + 6.dp.toPx(), needle.y - 8.dp.toPx()),
                    end = Offset(needle.x - 4.dp.toPx(), needle.y + 6.dp.toPx()),
                    strokeWidth = 7.dp.toPx(),
                    cap = StrokeCap.Square
                )
                drawCircle(color = MonthlyAmber, radius = 2.4.dp.toPx(), center = needle)
            }

            // Left Heavy Editorial Typography
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(start = 20.dp, end = 128.dp, top = 22.dp, bottom = 18.dp),
                verticalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    text = "VINYL PRESS // ${report.periodLabel}",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = 1.1.sp
                    ),
                    color = MonthlyInk.copy(alpha = 0.68f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = heroNum,
                        style = MaterialTheme.typography.displayLarge.copy(
                            fontFamily = FontFamily.SansSerif,
                            fontSize = heroFontSize,
                            lineHeight = heroFontSize * 0.96f,
                            fontWeight = FontWeight.Black,
                            letterSpacing = (-2.2).sp
                        ),
                        color = MonthlyInk,
                        maxLines = 1,
                        softWrap = false
                    )

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .background(MonthlyInk)
                                .padding(horizontal = 9.dp, vertical = 4.dp)
                        ) {
                            Text(
                                text = heroUnitEn,
                                style = MaterialTheme.typography.labelSmall.copy(
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.ExtraBold,
                                    letterSpacing = 1.4.sp
                                ),
                                color = Color.White
                            )
                        }
                        Text(
                            text = "本月聆听",
                            style = MaterialTheme.typography.labelMedium.copy(
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Bold
                            ),
                            color = MonthlyInk.copy(alpha = 0.78f),
                            maxLines = 1
                        )
                    }
                }

                Text(
                    text = "累计落针 ${report.totalPlayCount} 次 · 相遇 ${report.uniqueArtistCount} 位创作者",
                    style = MaterialTheme.typography.bodySmall.copy(
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium
                    ),
                    color = MonthlyInk.copy(alpha = 0.74f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }

        // Crisp 1dp #111318 horizontal rule
        HorizontalDivider(thickness = 1.dp, color = MonthlyInk)

        // 3-Column Editorial Stat Strip with crisp vertical hairlines
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            MonthlyHeroStatCell(
                value = "${report.uniqueTrackCount}",
                label = "落针唱片",
                modifier = Modifier.weight(1f)
            )
            Box(
                modifier = Modifier
                    .width(1.dp)
                    .height(38.dp)
                    .background(MonthlyInk)
            )
            MonthlyHeroStatCell(
                value = "${report.completedTrackPlays}",
                label = "完播曲目",
                modifier = Modifier.weight(1f)
            )
            Box(
                modifier = Modifier
                    .width(1.dp)
                    .height(38.dp)
                    .background(MonthlyInk)
            )
            MonthlyHeroStatCell(
                value = "${report.longestStreakDays} 天",
                label = "最长连听",
                modifier = Modifier.weight(1f)
            )
        }
    }
}

@Composable
private fun MonthlyHeroStatCell(
    value: String,
    label: String,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier.padding(horizontal = 8.dp),
        horizontalAlignment = Alignment.Start,
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        Text(
            text = value,
            style = MaterialTheme.typography.titleLarge.copy(
                fontFamily = FontFamily.SansSerif,
                fontSize = 22.sp,
                fontWeight = FontWeight.Black,
                letterSpacing = (-0.5).sp
            ),
            color = MonthlyInk,
            maxLines = 1
        )
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall.copy(
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold
            ),
            color = MonthlyInk.copy(alpha = 0.70f),
            maxLines = 1
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 2 — PITCH-BLACK CIRCADIAN WAVE (#0C0E12)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlyCircadianWaveBand(report: ListeningReport) {
    val (moodTitle, moodWindow) = remember(report.peakHour, report.hasPreciseHourlyData) {
        resolveMonthlyCircadianMood(report.peakHour, report.hasPreciseHourlyData)
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlyPitchBlack)
            .padding(horizontal = 20.dp, vertical = 26.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        MonthlyBandKickerRow(
            kicker = "CIRCADIAN WAVE // 24H",
            kickerColor = MonthlyAmber.copy(alpha = 0.88f),
            markColor = Color.White.copy(alpha = 0.65f)
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.Top
        ) {
            Column(
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.weight(1f)
            ) {
                Text(
                    text = moodTitle,
                    style = MaterialTheme.typography.headlineSmall.copy(
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Black
                    ),
                    color = Color.White,
                    maxLines = 1
                )
                Text(
                    text = moodWindow,
                    style = MaterialTheme.typography.labelMedium.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp
                    ),
                    color = Color(0xFF8B93A1)
                )
            }

            if (report.hasPreciseHourlyData && report.peakHour != null) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .background(MonthlyAmber)
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                ) {
                    Text(
                        text = String.format(Locale.US, "PEAK HOUR / %02d:00", report.peakHour),
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.ExtraBold,
                            letterSpacing = 0.6.sp
                        ),
                        color = MonthlyPitchBlack
                    )
                }
            }
        }

        // 24-Hour Golden-Amber Studio Equalizer Wave + Dashed Horizon + Mirrored Reflection
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(132.dp)
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                if (size.width <= 0f || size.height <= 0f) return@Canvas
                val horizonY = size.height * 0.72f
                val maxUpH = size.height * 0.60f
                val maxDownH = size.height * 0.22f

                // Dashed amber horizon line
                drawLine(
                    color = MonthlyAmber.copy(alpha = 0.45f),
                    start = Offset(0f, horizonY),
                    end = Offset(size.width, horizonY),
                    strokeWidth = 1.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 7f), 0f)
                )

                val count = 24
                val slotW = size.width / count.toFloat()
                val barW = (slotW * 0.56f).coerceIn(3.dp.toPx(), 10.dp.toPx())

                if (report.hasPreciseHourlyData) {
                    val safeHours = List(24) { report.hourlyMinutes.getOrElse(it) { 0 } }
                    val maxVal = (safeHours.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()

                    for (h in 0 until 24) {
                        val v = safeHours[h]
                        val cx = slotW * h + slotW / 2f
                        val left = cx - barW / 2f
                        val isPeak = h == report.peakHour && v > 0

                        if (v > 0) {
                            val norm = (v / maxVal).coerceIn(0.10f, 1f)
                            val upH = norm * maxUpH
                            val downH = norm * maxDownH

                            // Above-horizon golden amber bar
                            drawRoundRect(
                                color = if (isPeak) MonthlyAmberBright else MonthlyAmber,
                                topLeft = Offset(left, horizonY - upH),
                                size = Size(barW, upH),
                                cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx())
                            )

                            // Peak crown beacon
                            if (isPeak) {
                                drawCircle(
                                    color = MonthlyAmberBright,
                                    radius = 3.dp.toPx(),
                                    center = Offset(cx, (horizonY - upH - 8.dp.toPx()).coerceAtLeast(4.dp.toPx()))
                                )
                            }

                            // Faint mirrored reflection below horizon
                            drawRoundRect(
                                color = MonthlyAmber.copy(alpha = if (isPeak) 0.28f else 0.16f),
                                topLeft = Offset(left, horizonY + 3.dp.toPx()),
                                size = Size(barW, downH),
                                cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx())
                            )
                        } else {
                            // Crisp quiet studio baseline tick
                            val idleH = 3.5.dp.toPx()
                            drawRoundRect(
                                color = MonthlyAmber.copy(alpha = 0.22f),
                                topLeft = Offset(left, horizonY - idleH),
                                size = Size(barW, idleH),
                                cornerRadius = CornerRadius(1.dp.toPx(), 1.dp.toPx())
                            )
                        }
                    }
                } else {
                    // Clean rhythm standby graphic when no precise hourly ledger data yet
                    for (h in 0 until 24) {
                        val cx = slotW * h + slotW / 2f
                        val left = cx - barW / 2f
                        val pulseH = (6f + ((h * 7) % 5) * 3f).dp.toPx()
                        drawRoundRect(
                            color = MonthlyAmber.copy(alpha = 0.24f),
                            topLeft = Offset(left, horizonY - pulseH),
                            size = Size(barW, pulseH),
                            cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx())
                        )
                        drawRoundRect(
                            color = MonthlyAmber.copy(alpha = 0.09f),
                            topLeft = Offset(left, horizonY + 3.dp.toPx()),
                            size = Size(barW, pulseH * 0.45f),
                            cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx())
                        )
                    }
                }
            }

            if (!report.hasPreciseHourlyData) {
                Text(
                    text = "STANDBY // 聆听更多曲目以绘制 24H 声波",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 10.sp
                    ),
                    color = MonthlyAmber.copy(alpha = 0.72f),
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = 12.dp)
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            listOf("00:00", "06:00", "12:00", "18:00", "23:00").forEach { tick ->
                Text(
                    text = tick,
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 10.sp
                    ),
                    color = Color(0xFF7B8392)
                )
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 3 — ACID-LIME STUDIO MATRIX (#D6F16D)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlyStudioMatrixBand(report: ListeningReport) {
    val yearMonth = remember(report.activeDayKeys, report.year) {
        resolveMonthlyYearMonth(report)
    }
    val daysInMonth = yearMonth.lengthOfMonth()
    val activeDaySet = remember(report.activeDayKeys, yearMonth) {
        extractActiveDaysForMonth(report.activeDayKeys, yearMonth)
    }
    val activeBadgeCount = if (activeDaySet.isNotEmpty()) activeDaySet.size else report.activeDays

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlyAcidLime)
            .padding(horizontal = 20.dp, vertical = 26.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        MonthlyBandKickerRow(
            kicker = "MONTHLY STUDIO MATRIX",
            kickerColor = MonthlyInk,
            markColor = MonthlyInk
        )

        // Weekday vs Weekend Split Bar (only when precise hourly/date ledger data exists)
        if (report.hasPreciseHourlyData) {
            val weekdayPct = (report.weekdayListenRatio * 100f).coerceIn(0f, 100f)
            val weekendPct = (100f - weekdayPct).coerceIn(0f, 100f)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.Bottom
                ) {
                    Text(
                        text = String.format(Locale.US, "工作日 %.1f%%", weekdayPct),
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Black
                        ),
                        color = MonthlyInk
                    )
                    Text(
                        text = String.format(Locale.US, "周末 %.1f%%", weekendPct),
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = MonthlyInk.copy(alpha = 0.72f)
                    )
                }

                // Thick #111318 Split Proportion Bar
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(12.dp)
                ) {
                    if (size.width <= 0f || size.height <= 0f) return@Canvas
                    val splitX = (size.width * report.weekdayListenRatio.coerceIn(0f, 1f))
                    // Outlined track
                    drawRect(
                        color = MonthlyInk,
                        style = Stroke(width = 1.5.dp.toPx())
                    )
                    // Solid black weekday fill
                    if (splitX > 1f) {
                        drawRect(
                            color = MonthlyInk,
                            topLeft = Offset.Zero,
                            size = Size(splitX, size.height)
                        )
                    }
                    // Subtle diagonal hatching in weekend segment
                    val step = 7.dp.toPx().coerceAtLeast(1f)
                    var x = splitX + step
                    while (x < size.width + size.height) {
                        val sx = x.coerceIn(splitX, size.width)
                        val ex = (x - size.height).coerceIn(splitX, size.width)
                        drawLine(
                            color = MonthlyInk.copy(alpha = 0.25f),
                            start = Offset(sx, 0f),
                            end = Offset(ex, size.height),
                            strokeWidth = 1.dp.toPx()
                        )
                        x += step
                    }
                }
            }

            HorizontalDivider(thickness = 1.dp, color = MonthlyInk.copy(alpha = 0.22f))
        }

        // Active Days Badge + Header
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(4.dp))
                    .background(MonthlyInk)
                    .padding(horizontal = 10.dp, vertical = 5.dp)
            ) {
                Text(
                    text = "$activeBadgeCount/$daysInMonth ACTIVE DAYS",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.ExtraBold,
                        letterSpacing = 0.8.sp
                    ),
                    color = MonthlyAcidLime
                )
            }

            Text(
                text = "本月活跃记录 · 本月日历",
                style = MaterialTheme.typography.labelMedium.copy(
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = MonthlyInk
            )
        }

        // 7-Column Circular Day Calendar Grid (1..daysInMonth)
        val rows = remember(daysInMonth) { (1..daysInMonth).chunked(7) }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            rows.forEach { weekDays ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    weekDays.forEach { day ->
                        val isActive = day in activeDaySet
                        MonthlyCalendarDayCircle(
                            day = day,
                            isActive = isActive,
                            modifier = Modifier
                                .weight(1f)
                                .aspectRatio(1f)
                        )
                    }
                    repeat(7 - weekDays.size) {
                        Spacer(
                            modifier = Modifier
                                .weight(1f)
                                .aspectRatio(1f)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MonthlyCalendarDayCircle(
    day: Int,
    isActive: Boolean,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier,
        contentAlignment = Alignment.Center
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            if (size.width <= 0f || size.height <= 0f) return@Canvas
            val r = (size.minDimension / 2f - 1.dp.toPx()).coerceAtLeast(1f)
            val c = Offset(size.width / 2f, size.height / 2f)
            if (isActive) {
                drawCircle(color = MonthlyInk, radius = r, center = c)
                // Crisp dotted inner ring inside solid active circle
                drawCircle(
                    color = MonthlyAcidLime.copy(alpha = 0.65f),
                    radius = (r - 3.2.dp.toPx()).coerceAtLeast(1f),
                    center = c,
                    style = Stroke(
                        width = 1.dp.toPx(),
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f, 3.5f), 0f)
                    )
                )
            } else {
                drawCircle(
                    color = MonthlyInk.copy(alpha = 0.25f),
                    radius = r,
                    center = c,
                    style = Stroke(width = 1.dp.toPx())
                )
            }
        }
        Text(
            text = "$day",
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = if (isActive) 12.sp else 11.sp,
                fontWeight = if (isActive) FontWeight.ExtraBold else FontWeight.Medium
            ),
            color = if (isActive) Color.White else MonthlyInk.copy(alpha = 0.48f),
            maxLines = 1
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 4 — WARM NEWSPRINT PAPER (#F5F3EE) — HEAVY ROTATION / 常听黑胶
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlyHeavyRotationBand(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    val tracks = report.topTracks.take(5)
    val hero = tracks.firstOrNull() ?: return
    val runners = tracks.drop(1)
    val totalMs = report.totalListenedMs.coerceAtLeast(1L)
    val maxTrackMs = hero.listenedMs.coerceAtLeast(1L)
    val heroShareRatio = (hero.listenedMs.toFloat() / totalMs.toFloat()).coerceIn(0f, 1f)
    val isHeroCurrent = currentTrackId == hero.track.id

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlyNewsprint)
            .padding(horizontal = 20.dp, vertical = 26.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        MonthlyBandKickerRow(
            kicker = "HEAVY ROTATION",
            kickerColor = MonthlyInk.copy(alpha = 0.65f),
            markColor = MonthlyInk
        )

        // Title + Oversized Hollow Stroked #01 Numeral on Right
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = "常听黑胶",
                style = MaterialTheme.typography.headlineMedium.copy(
                    fontSize = 28.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-0.5).sp
                ),
                color = MonthlyInk
            )

            HollowOutlinedNumeral(
                text = "#01",
                strokeColor = MonthlyInk.copy(alpha = 0.32f),
                modifier = Modifier
                    .width(92.dp)
                    .height(48.dp)
            )
        }

        // Hero #01 Vinyl Showcase (tappable to play)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(8.dp))
                .clickable { onPlayTrack(hero.track) }
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            // 124.dp square album cover + dark grooved vinyl peeking out on right
            Box(
                modifier = Modifier
                    .width(164.dp)
                    .height(124.dp),
                contentAlignment = Alignment.CenterStart
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    if (size.width <= 0f || size.height <= 0f) return@Canvas
                    val discR = 57.dp.toPx()
                    val cx = 104.dp.toPx()
                    val cy = size.height / 2f
                    drawCircle(color = MonthlyInk, radius = discR, center = Offset(cx, cy))
                    drawCircle(
                        color = Color.White.copy(alpha = 0.14f),
                        radius = discR * 0.82f,
                        center = Offset(cx, cy),
                        style = Stroke(width = 1.dp.toPx())
                    )
                    drawCircle(
                        color = Color.White.copy(alpha = 0.10f),
                        radius = discR * 0.62f,
                        center = Offset(cx, cy),
                        style = Stroke(width = 1.dp.toPx())
                    )
                    drawCircle(color = MonthlyAmber, radius = 18.dp.toPx(), center = Offset(cx, cy))
                    drawCircle(color = MonthlyBurntOrange, radius = 9.dp.toPx(), center = Offset(cx, cy))
                    drawCircle(color = MonthlyNewsprint, radius = 3.5.dp.toPx(), center = Offset(cx, cy))
                }

                Box(
                    modifier = Modifier
                        .size(124.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .border(1.2.dp, MonthlyInk, RoundedCornerShape(4.dp))
                        .background(MonthlyInk)
                ) {
                    AlbumArtwork(
                        url = hero.track.coverUrl,
                        contentDescription = hero.track.title,
                        size = 124.dp,
                        cornerRadius = 4.dp
                    )
                }
            }

            Spacer(Modifier.width(14.dp))

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text(
                        text = hero.track.title,
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontSize = 18.sp,
                            fontWeight = FontWeight.Black,
                            lineHeight = 22.sp
                        ),
                        color = if (isHeroCurrent) MonthlyKleinBlue else MonthlyInk,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false)
                    )
                    if (isHeroCurrent && isPlaying) {
                        MiniEqualizerIndicator(isPlaying = true, color = MonthlyKleinBlue)
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.ChevronRight,
                            contentDescription = "播放",
                            tint = MonthlyInk,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }

                Text(
                    text = hero.track.artist,
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium
                    ),
                    color = MonthlyInk.copy(alpha = 0.65f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                Spacer(Modifier.height(4.dp))

                Text(
                    text = "${formatMonthlyDurationCn(hero.listenedMs)} · 占总时长 ${
                        String.format(Locale.US, "%.1f%%", heroShareRatio * 100f)
                    }",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = MonthlyInk.copy(alpha = 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                // Crisp black horizontal share bar
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(6.dp)
                        .background(MonthlyInk.copy(alpha = 0.14f))
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(heroShareRatio.coerceIn(0.10f, 1f))
                            .fillMaxHeight()
                            .background(MonthlyInk)
                    )
                }
            }
        }

        // Ranks #02 – #05
        if (runners.isNotEmpty()) {
            Column {
                runners.forEachIndexed { idx, stat ->
                    HorizontalDivider(thickness = 1.dp, color = MonthlyInk.copy(alpha = 0.14f))
                    MonthlyRankedTrackRow(
                        rank = idx + 2,
                        stat = stat,
                        barRatio = (stat.listenedMs.toFloat() / maxTrackMs.toFloat()).coerceIn(0.08f, 1f),
                        isCurrent = currentTrackId == stat.track.id,
                        isPlaying = isPlaying,
                        onClick = { onPlayTrack(stat.track) }
                    )
                }
            }
        }
    }
}

@Composable
private fun MonthlyRankedTrackRow(
    rank: Int,
    stat: RankedTrackStat,
    barRatio: Float,
    isCurrent: Boolean,
    isPlaying: Boolean,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = String.format(Locale.US, "%02d", rank),
            style = MaterialTheme.typography.titleMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 17.sp,
                fontWeight = FontWeight.Black
            ),
            color = MonthlyInk,
            modifier = Modifier.width(26.dp)
        )

        Box(
            modifier = Modifier
                .size(44.dp)
                .clip(RoundedCornerShape(3.dp))
                .border(0.9.dp, MonthlyInk.copy(alpha = 0.30f), RoundedCornerShape(3.dp))
        ) {
            AlbumArtwork(
                url = stat.track.coverUrl,
                contentDescription = stat.track.title,
                size = 44.dp,
                cornerRadius = 3.dp
            )
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Text(
                text = stat.track.title,
                style = MaterialTheme.typography.bodyLarge.copy(
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = if (isCurrent) MonthlyKleinBlue else MonthlyInk,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = stat.track.artist,
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp),
                color = MonthlyInk.copy(alpha = 0.62f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(3.dp)
                    .background(MonthlyInk.copy(alpha = 0.12f))
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(barRatio)
                        .fillMaxHeight()
                        .background(if (isCurrent) MonthlyKleinBlue else MonthlyInk)
                )
            }
        }

        if (isCurrent && isPlaying) {
            MiniEqualizerIndicator(isPlaying = true, color = MonthlyKleinBlue)
        } else {
            Text(
                text = formatMonthlyCompactDurationEn(stat.listenedMs),
                style = MaterialTheme.typography.labelMedium.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = MonthlyInk,
                maxLines = 1
            )
        }
    }
}

@Composable
private fun HollowOutlinedNumeral(
    text: String,
    strokeColor: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        if (size.width <= 0f || size.height <= 0f) return@Canvas
        drawIntoCanvas { canvas ->
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 2.6f
                color = strokeColor.toArgb()
                textSize = size.height * 0.92f
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                textAlign = Paint.Align.RIGHT
            }
            val fm = paint.fontMetrics
            val baseline = size.height / 2f - (fm.ascent + fm.descent) / 2f
            canvas.nativeCanvas.drawText(text, size.width - 2f, baseline, paint)
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 5 — KLEIN-COBALT ROYAL BLUE (#1C45B8) — ARTIST BILLING / 偏爱创作者
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlyArtistBillingBand(report: ListeningReport) {
    val lead = report.topArtists.firstOrNull() ?: return
    val runners = report.topArtists.drop(1).take(4)
    val totalArtistMs = report.topArtists.sumOf { it.listenedMs }
        .coerceAtLeast(report.totalListenedMs)
        .coerceAtLeast(1L)
    val leadMs = lead.listenedMs.coerceAtLeast(1L)
    val leadSharePct = ((lead.listenedMs.toFloat() / totalArtistMs.toFloat()) * 100f).coerceIn(0f, 100f)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlyKleinBlue)
            .padding(horizontal = 20.dp, vertical = 26.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        MonthlyBandKickerRow(
            kicker = "ARTIST BILLING",
            kickerColor = Color.White.copy(alpha = 0.74f),
            markColor = Color.White
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = "偏爱创作者",
                style = MaterialTheme.typography.headlineMedium.copy(
                    fontSize = 28.sp,
                    fontWeight = FontWeight.Black
                ),
                color = Color.White
            )

            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(4.dp))
                    .background(MonthlyAcidLime)
                    .padding(horizontal = 10.dp, vertical = 5.dp)
            ) {
                Text(
                    text = "${report.uniqueArtistCount} ARTISTS",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.ExtraBold,
                        letterSpacing = 0.8.sp
                    ),
                    color = MonthlyInk
                )
            }
        }

        // Hero #01 Artist — Giant White Stacked Typography
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                text = lead.name,
                style = MaterialTheme.typography.displaySmall.copy(
                    fontSize = 33.sp,
                    lineHeight = 37.sp,
                    fontWeight = FontWeight.Black,
                    letterSpacing = (-0.6).sp
                ),
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = String.format(Locale.US, "01 / %.1f%%", leadSharePct),
                    style = MaterialTheme.typography.labelLarge.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.ExtraBold
                    ),
                    color = MonthlyAcidLime
                )
                Text(
                    text = "${formatMonthlyDurationCn(lead.listenedMs)} · ${lead.playCount} 次",
                    style = MaterialTheme.typography.labelMedium.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium
                    ),
                    color = Color.White.copy(alpha = 0.86f)
                )
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(2.dp)
                    .background(Color.White)
            )
        }

        // Ranks 02 – 05 Crisp White Rows
        if (runners.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                runners.forEachIndexed { idx, artist ->
                    MonthlyArtistRunnerRow(
                        rank = idx + 2,
                        artist = artist,
                        sharePct = ((artist.listenedMs.toFloat() / totalArtistMs.toFloat()) * 100f).coerceIn(0f, 100f),
                        barRatio = (artist.listenedMs.toFloat() / leadMs.toFloat()).coerceIn(0.10f, 1f)
                    )
                }
            }
        }
    }
}

@Composable
private fun MonthlyArtistRunnerRow(
    rank: Int,
    artist: RankedArtistStat,
    sharePct: Float,
    barRatio: Float
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = String.format(Locale.US, "%02d", rank),
                style = MaterialTheme.typography.labelMedium.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.ExtraBold
                ),
                color = MonthlyAcidLime,
                modifier = Modifier.width(26.dp)
            )
            Text(
                text = artist.name,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )
            Spacer(Modifier.width(10.dp))
            Text(
                text = String.format(
                    Locale.US,
                    "%.1f%% · %s",
                    sharePct,
                    formatMonthlyCompactDurationEn(artist.listenedMs)
                ),
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 11.sp
                ),
                color = Color.White.copy(alpha = 0.82f)
            )
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(2.dp)
                .background(Color.White.copy(alpha = 0.22f))
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(barRatio)
                    .fillMaxHeight()
                    .background(Color.White)
            )
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// BAND 6 — WARM NEWSPRINT PAPER (#F5F3EE) — STUDIO TELEMETRY / 探索与沉浸
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun MonthlyStudioTelemetryBand(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    isExportingPoster: Boolean,
    onPlayTrack: (Track) -> Unit,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit
) {
    val safePlays = report.totalPlayCount.coerceAtLeast(1).toFloat()
    val discoveryPct = ((report.uniqueTrackCount / safePlays) * 100f).coerceIn(0f, 100f)
    val completionPct = ((report.completedTrackPlays / safePlays) * 100f).coerceIn(0f, 100f)
    val repeatRatio = (report.repeatPlayCount / safePlays).coerceIn(0f, 1f)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MonthlyNewsprint)
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 26.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        MonthlyBandKickerRow(
            kicker = "STUDIO TELEMETRY",
            kickerColor = MonthlyInk.copy(alpha = 0.65f),
            markColor = MonthlyInk
        )

        Text(
            text = "探索与沉浸",
            style = MaterialTheme.typography.headlineMedium.copy(
                fontSize = 26.sp,
                fontWeight = FontWeight.Black
            ),
            color = MonthlyInk
        )

        // Sub-block A — 初次记录 / 重听
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                MonthlyEditorialBox(
                    kicker = "首次探索",
                    value = String.format(Locale.US, "%.1f%%", discoveryPct),
                    caption = "${report.uniqueTrackCount} 首",
                    modifier = Modifier.weight(1f)
                )
                MonthlyEditorialBox(
                    kicker = "完播率",
                    value = String.format(Locale.US, "%.1f%%", completionPct),
                    caption = "${report.completedTrackPlays} 次完播",
                    modifier = Modifier.weight(1f)
                )
            }

            // Repeat play proportional bar
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Text(
                        text = "重听 ${report.repeatPlayCount} 次",
                        style = MaterialTheme.typography.labelMedium.copy(
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = MonthlyInk
                    )
                    Text(
                        text = String.format(Locale.US, "%.1f%% REPEAT", repeatRatio * 100f),
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = MonthlyInk.copy(alpha = 0.68f)
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(7.dp)
                        .border(1.dp, MonthlyInk)
                ) {
                    if (repeatRatio > 0f) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(repeatRatio.coerceIn(0.06f, 1f))
                                .fillMaxHeight()
                                .background(MonthlyInk)
                        )
                    }
                }
            }

            // Most Repeated Track row (if available, clickable to play!)
            report.mostRepeatedTrack?.let { repeated ->
                val isRepCurrent = currentTrackId == repeated.track.id
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .border(1.dp, MonthlyInk, RoundedCornerShape(4.dp))
                        .clip(RoundedCornerShape(4.dp))
                        .clickable { onPlayTrack(repeated.track) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(40.dp)
                            .clip(RoundedCornerShape(3.dp))
                            .border(0.8.dp, MonthlyInk.copy(alpha = 0.35f), RoundedCornerShape(3.dp))
                    ) {
                        AlbumArtwork(
                            url = repeated.track.coverUrl,
                            contentDescription = repeated.track.title,
                            size = 40.dp,
                            cornerRadius = 3.dp
                        )
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp)
                    ) {
                        Text(
                            text = "最常重听 · 循环 ${repeated.playCount} 次",
                            style = MaterialTheme.typography.labelSmall.copy(
                                fontFamily = FontFamily.Monospace,
                                fontSize = 10.sp,
                                fontWeight = FontWeight.Bold
                            ),
                            color = MonthlyBurntOrange
                        )
                        Text(
                            text = "${repeated.track.title} — ${repeated.track.artist}",
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold
                            ),
                            color = if (isRepCurrent) MonthlyKleinBlue else MonthlyInk,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    if (isRepCurrent && isPlaying) {
                        MiniEqualizerIndicator(isPlaying = true, color = MonthlyKleinBlue)
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.PlayArrow,
                            contentDescription = "播放最常重听曲目",
                            tint = MonthlyInk,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }
        }

        // Sub-block B — 聆听深度 (shown when sessionCount > 0)
        if (report.sessionCount > 0) {
            HorizontalDivider(thickness = 1.dp, color = MonthlyInk.copy(alpha = 0.16f))

            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "聆听深度",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Black
                        ),
                        color = MonthlyInk
                    )
                    Text(
                        text = "${report.sessionCount} SESSIONS",
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = MonthlyInk.copy(alpha = 0.65f)
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    MonthlyEditorialBox(
                        kicker = "平均时长",
                        value = formatSessionMmSs(report.averageSessionMs),
                        caption = "单次连续声景",
                        modifier = Modifier.weight(1f)
                    )
                    MonthlyEditorialBox(
                        kicker = "最长时长",
                        value = formatSessionMmSs(report.longestSessionMs),
                        caption = "沉浸峰值纪录",
                        modifier = Modifier.weight(1f)
                    )
                }

                // 3-Column Session Depth Breakdown (<10m / 10–30m / 深听 ≥30m)
                val maxBucket = maxOf(
                    report.shortSessionCount,
                    report.mediumSessionCount,
                    report.deepSessionCount,
                    1
                ).toFloat()

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .border(1.dp, MonthlyInk, RoundedCornerShape(4.dp))
                        .padding(horizontal = 12.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.Bottom
                ) {
                    MonthlySessionBucketColumn(
                        label = "<10m",
                        count = report.shortSessionCount,
                        ratio = report.shortSessionCount / maxBucket,
                        barColor = MonthlyInk.copy(alpha = 0.55f),
                        modifier = Modifier.weight(1f)
                    )
                    MonthlySessionBucketColumn(
                        label = "10–30m",
                        count = report.mediumSessionCount,
                        ratio = report.mediumSessionCount / maxBucket,
                        barColor = MonthlyInk,
                        modifier = Modifier.weight(1f)
                    )
                    MonthlySessionBucketColumn(
                        label = "深听 ≥30m",
                        count = report.deepSessionCount,
                        ratio = report.deepSessionCount / maxBucket,
                        barColor = MonthlyBurntOrange,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }

        // Dedicated Monthly Poetic Closing Quote (1:1 with iOS & Monthly Long Poster)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(IntrinsicSize.Min),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .width(2.5.dp)
                    .fillMaxHeight()
                    .background(MonthlyInk)
            )
            Text(
                text = poeticClosingLineFor(report),
                style = MaterialTheme.typography.bodyMedium.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 14.sp,
                    lineHeight = 22.sp
                ),
                color = MonthlyInk.copy(alpha = 0.86f),
                modifier = Modifier.weight(1f)
            )
        }

        // Editorial Colophon Footer (ZERO legacy disclaimers!)
        HorizontalDivider(thickness = 1.dp, color = MonthlyInk)

        Text(
            text = "LX PURE AUDIO PRESS // END OF SIDE",
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = 1.2.sp
            ),
            color = MonthlyInk.copy(alpha = 0.62f),
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth()
        )

        // Bold Pitch-Black Save & Share Poster Buttons
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Surface(
                onClick = { if (!isExportingPoster) onSavePoster() },
                shape = RoundedCornerShape(8.dp),
                color = MonthlyInk,
                modifier = Modifier.weight(1.45f)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isExportingPoster) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = Color.White
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.Download,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(17.dp)
                        )
                    }
                    Spacer(Modifier.width(7.dp))
                    Text(
                        text = if (isExportingPoster) "正在压制…" else "保存黑胶手账",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontSize = 15.sp,
                            fontWeight = FontWeight.ExtraBold
                        ),
                        color = Color.White,
                        maxLines = 1
                    )
                }
            }

            Surface(
                onClick = { if (!isExportingPoster) onSharePoster() },
                shape = RoundedCornerShape(8.dp),
                color = MonthlyNewsprint,
                border = BorderStroke(1.4.dp, MonthlyInk),
                modifier = Modifier.weight(1f)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Share,
                        contentDescription = null,
                        tint = MonthlyInk,
                        modifier = Modifier.size(16.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = "分享",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontSize = 15.sp,
                            fontWeight = FontWeight.ExtraBold
                        ),
                        color = MonthlyInk,
                        maxLines = 1
                    )
                }
            }
        }

        Spacer(Modifier.height(8.dp))
    }
}

@Composable
private fun MonthlyEditorialBox(
    kicker: String,
    value: String,
    caption: String,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier
            .border(1.dp, MonthlyInk, RoundedCornerShape(4.dp))
            .padding(horizontal = 12.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        Text(
            text = kicker,
            style = MaterialTheme.typography.labelSmall.copy(
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold
            ),
            color = MonthlyInk.copy(alpha = 0.65f),
            maxLines = 1
        )
        Text(
            text = value,
            style = MaterialTheme.typography.headlineSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 22.sp,
                fontWeight = FontWeight.Black
            ),
            color = MonthlyInk,
            maxLines = 1
        )
        Text(
            text = caption,
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp
            ),
            color = MonthlyInk.copy(alpha = 0.68f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun MonthlySessionBucketColumn(
    label: String,
    count: Int,
    ratio: Float,
    barColor: Color,
    modifier: Modifier = Modifier
) {
    val barHeight = (ratio.coerceIn(0f, 1f) * 48f).coerceAtLeast(if (count > 0) 8f else 3f).dp
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text(
            text = "$count",
            style = MaterialTheme.typography.labelMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 13.sp,
                fontWeight = FontWeight.Black
            ),
            color = MonthlyInk
        )
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp),
            contentAlignment = Alignment.BottomCenter
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.62f)
                    .height(barHeight)
                    .background(if (count > 0) barColor else MonthlyInk.copy(alpha = 0.14f))
            )
        }
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold
            ),
            color = MonthlyInk.copy(alpha = 0.72f),
            maxLines = 1
        )
    }
}

@Composable
private fun MonthlyBandKickerRow(
    kicker: String,
    kickerColor: Color,
    markColor: Color
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = kicker,
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                fontWeight = FontWeight.ExtraBold,
                letterSpacing = 1.3.sp
            ),
            color = kickerColor
        )
        Text(
            text = "+",
            style = MaterialTheme.typography.titleMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold
            ),
            color = markColor
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHARED MONTHLY FORMATTING & DATE HELPERS (used by Screen + Poster Renderer)
// ─────────────────────────────────────────────────────────────────────────────

internal fun formatMonthlyHeroDuration(totalListenedMs: Long): Pair<String, String> {
    val safeMs = totalListenedMs.coerceAtLeast(0L)
    val totalMinutesFloat = safeMs / 60_000f
    return when {
        totalMinutesFloat >= 60f -> {
            val hours = safeMs / 3_600_000.0
            val num = if (hours >= 100.0) "${hours.toInt()}" else String.format(Locale.US, "%.1f", hours)
            num to "HOURS"
        }
        totalMinutesFloat >= 1f -> "${totalMinutesFloat.toInt()}" to "MINUTES"
        safeMs > 0L -> "${(safeMs / 1_000L).coerceAtLeast(1L)}" to "SECONDS"
        else -> "0" to "MINUTES"
    }
}

internal fun resolveMonthlyCircadianMood(
    peakHour: Int?,
    hasPreciseHourlyData: Boolean
): Pair<String, String> {
    if (!hasPreciseHourlyData || peakHour == null) {
        return "静谧待机" to "等待 24H 节律数据"
    }
    return when (peakHour.coerceIn(0, 23)) {
        in 5..11 -> "晨间序曲" to "05:00 — 11:59"
        in 12..16 -> "午后漫游" to "12:00 — 16:59"
        in 17..21 -> "黄昏声场" to "17:00 — 21:59"
        else -> "深夜巡航" to "22:00 — 04:59"
    }
}

internal fun resolveMonthlyYearMonth(report: ListeningReport): YearMonth {
    val parsed = report.activeDayKeys.firstOrNull()?.let { key ->
        runCatching { LocalDate.parse(key) }.getOrNull()
    }
    return if (parsed != null) {
        YearMonth.of(parsed.year, parsed.monthValue)
    } else {
        val now = LocalDate.now()
        YearMonth.of(now.year, now.monthValue)
    }
}

internal fun extractActiveDaysForMonth(
    activeDayKeys: List<String>,
    yearMonth: YearMonth
): Set<Int> {
    val result = HashSet<Int>()
    for (key in activeDayKeys) {
        val date = runCatching { LocalDate.parse(key) }.getOrNull() ?: continue
        if (date.year == yearMonth.year && date.monthValue == yearMonth.monthValue) {
            result.add(date.dayOfMonth)
        }
    }
    return result
}

internal fun formatMonthlyDurationCn(ms: Long): String {
    val safeMs = ms.coerceAtLeast(0L)
    val mins = safeMs / 60_000L
    return when {
        mins >= 60L -> String.format(Locale.US, "%.1f 小时", safeMs / 3_600_000.0)
        mins >= 1L -> "$mins 分钟"
        safeMs > 0L -> "${(safeMs / 1_000L).coerceAtLeast(1L)} 秒"
        else -> "0 分钟"
    }
}

internal fun formatMonthlyCompactDurationEn(ms: Long): String {
    val safeMs = ms.coerceAtLeast(0L)
    val totalSec = safeMs / 1_000L
    val mins = totalSec / 60L
    return when {
        mins >= 60L -> "${mins / 60L}h${mins % 60L}m"
        mins >= 1L -> "${mins}m"
        totalSec > 0L -> "${totalSec}s"
        else -> "0s"
    }
}

internal fun formatSessionMmSs(ms: Long): String {
    val totalSeconds = (ms.coerceAtLeast(0L) / 1_000L)
    val mins = totalSeconds / 60L
    val secs = totalSeconds % 60L
    return String.format(Locale.US, "%02d:%02d", mins, secs)
}
