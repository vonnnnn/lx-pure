package com.lxpure.music.ui.report

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lxpure.music.domain.model.ListeningReport
import com.lxpure.music.domain.model.RankedArtistStat
import com.lxpure.music.domain.model.RankedTrackStat
import com.lxpure.music.domain.model.Track
import com.lxpure.music.ui.components.AlbumArtwork
import com.lxpure.music.ui.components.MiniEqualizerIndicator
import java.util.Locale

internal val AnnualObsidian = Color(0xFF07090F)
internal val AnnualObsidianDeep = Color(0xFF0B101D)
internal val AnnualGlassFill = Color(0x18FFFFFF)
internal val AnnualChampagneBright = Color(0xFFF8E7C6)
internal val AnnualChampagne = Color(0xFFE5C48B)
internal val AnnualChampagneDeep = Color(0xFFC89B54)
internal val AnnualGlacierCyan = Color(0xFF6BC7FF)
internal val AnnualIceBright = Color(0xFF9ADFFF)
internal val AnnualCobalt = Color(0xFF2B57D4)
internal val AnnualPrismViolet = Color(0xFF6B5CE7)
internal val AnnualIvory = Color(0xFFF6F2E9)
internal val AnnualSubInk = Color(0xFFA8B5CA)
internal val AnnualMutedInk = Color(0xFF6F7E98)
internal val AnnualMatteIvoryButton = Color(0xFFEFE3CA)

@Composable
internal fun AnnualReplayBody(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    isExportingPoster: Boolean,
    onPlayTrack: (Track) -> Unit,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit,
    scrollState: ScrollState = rememberScrollState()
) {
    val infiniteTransition = rememberInfiniteTransition(label = "annualVelvetAura")
    val auraPulse by infiniteTransition.animateFloat(
        initialValue = 0.86f,
        targetValue = 1.0f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 5200, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "annualVelvetAuraAlpha"
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    colors = listOf(AnnualObsidian, AnnualObsidianDeep, AnnualObsidian)
                )
            )
    ) {
        // Subtle Chapter-Flowing Velvet Obsidian Ambient Washes (Frameless — ZERO boxes!)
        Canvas(modifier = Modifier.fillMaxSize()) {
            if (size.width <= 0f || size.height <= 0f) return@Canvas
            val rGlacier = (size.width * 0.78f).coerceAtLeast(1f)
            val cGlacier = Offset(size.width * 0.16f, 150.dp.toPx())
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        AnnualGlacierCyan.copy(alpha = 0.11f * auraPulse),
                        Color.Transparent
                    ),
                    center = cGlacier,
                    radius = rGlacier
                ),
                center = cGlacier,
                radius = rGlacier
            )

            val rDusk = (size.width * 0.72f).coerceAtLeast(1f)
            val cDusk = Offset(size.width * 0.86f, 230.dp.toPx())
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        AnnualChampagne.copy(alpha = 0.11f * auraPulse),
                        Color.Transparent
                    ),
                    center = cDusk,
                    radius = rDusk
                ),
                center = cDusk,
                radius = rDusk
            )

            val rIndigo = (size.width * 0.90f).coerceAtLeast(1f)
            val cIndigo = Offset(size.width * 0.50f, size.height * 0.56f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        AnnualCobalt.copy(alpha = 0.10f * auraPulse),
                        Color.Transparent
                    ),
                    center = cIndigo,
                    radius = rIndigo
                ),
                center = cIndigo,
                radius = rIndigo
            )

            val rWarm = (size.width * 0.74f).coerceAtLeast(1f)
            val cWarm = Offset(size.width * 0.50f, size.height * 0.90f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        AnnualChampagneDeep.copy(alpha = 0.08f * auraPulse),
                        Color.Transparent
                    ),
                    center = cWarm,
                    radius = rWarm
                ),
                center = cWarm,
                radius = rWarm
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(scrollState)
                .navigationBarsPadding()
                .padding(horizontal = 24.dp, vertical = 18.dp)
        ) {
            // Chapter 0 — Frameless Album-Aura Opening Stage (ZERO pill capsule!)
            AnnualOpeningStageChapter(
                report = report,
                currentTrackId = currentTrackId,
                isPlaying = isPlaying,
                onPlayTrack = onPlayTrack
            )

            Spacer(Modifier.height(40.dp))

            // Chapter 01 — Frameless Annual Archetype
            AnnualArchetypeChapter(report = report)

            Spacer(Modifier.height(42.dp))

            // Chapter 02 — Frameless 12-Month Panoramic Skyline & Four Seasons
            AnnualSkylineChapter(report = report)

            // Chapter 03 — Song of the Year #01 Magazine Spread & Frameless Top 5
            if (report.topTracks.isNotEmpty()) {
                Spacer(Modifier.height(44.dp))
                AnnualTopTracksChapter(
                    report = report,
                    currentTrackId = currentTrackId,
                    isPlaying = isPlaying,
                    onPlayTrack = onPlayTrack
                )
            }

            // Chapter 04 — Artist of the Year Portrait & Frameless Top 5
            if (report.topArtists.isNotEmpty()) {
                Spacer(Modifier.height(44.dp))
                AnnualTopArtistsChapter(report = report)
            }

            // Chapter 05 — Midnight Soul Song & Frameless Archive Ledger
            Spacer(Modifier.height(44.dp))
            AnnualMidnightAndArchiveChapter(
                report = report,
                currentTrackId = currentTrackId,
                isPlaying = isPlaying,
                onPlayTrack = onPlayTrack
            )

            // Chapter 06 — Dedicated Annual Poetic Epilogue & Full Long-Poster Export
            Spacer(Modifier.height(44.dp))
            AnnualEpilogueChapter(
                report = report,
                isExportingPoster = isExportingPoster,
                onSavePoster = onSavePoster,
                onSharePoster = onSharePoster
            )

            Spacer(Modifier.height(18.dp))
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 0 — FRAMELESS ALBUM-AURA OPENING STAGE (ZERO TOP PILL CAPSULE)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualOpeningStageChapter(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    val leadTrack = report.topTracks.firstOrNull()?.track
    val (heroNum, heroUnit) = remember(report.totalListenedMs) {
        formatHeroDurationNumberAndUnit(report.totalListenedMs)
    }
    val metaphor = remember(report.totalListenedMs) {
        annualPoeticTimeMetaphor(report.totalListenedMs)
    }
    val metallicBrush = remember {
        Brush.linearGradient(
            colors = listOf(AnnualChampagneBright, AnnualChampagne, AnnualIceBright)
        )
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // Translucent giant year serif watermark behind whisper-clean frameless monospace title
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(92.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(
                text = "${report.year}",
                style = MaterialTheme.typography.displayLarge.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 96.sp,
                    lineHeight = 96.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 6.sp
                ),
                color = AnnualIvory.copy(alpha = 0.06f),
                maxLines = 1,
                softWrap = false
            )
            Text(
                text = "${report.year}  ·  ANNUAL REPLAY",
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = 3.2.sp
                ),
                color = AnnualChampagne.copy(alpha = 0.92f),
                maxLines = 1
            )
        }

        Spacer(Modifier.height(8.dp))

        // Frameless 176.dp #1 Cover + Sleek Dark Vinyl gliding behind + Soft Radial Aura
        Box(
            modifier = Modifier
                .width(276.dp)
                .height(216.dp)
                .clickable(enabled = leadTrack != null) {
                    leadTrack?.let(onPlayTrack)
                },
            contentAlignment = Alignment.Center
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                if (size.width <= 0f || size.height <= 0f) return@Canvas
                val auraCenter = Offset(size.width * 0.48f, size.height * 0.50f)
                val auraR = 132.dp.toPx().coerceAtLeast(1f)
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(
                            AnnualChampagne.copy(alpha = 0.24f),
                            AnnualGlacierCyan.copy(alpha = 0.11f),
                            Color.Transparent
                        ),
                        center = auraCenter,
                        radius = auraR
                    ),
                    center = auraCenter,
                    radius = auraR
                )

                val discR = 82.dp.toPx().coerceAtLeast(2f)
                val discCenter = Offset(size.width * 0.68f, size.height * 0.50f)
                drawCircle(color = Color(0xFF0A0D16), radius = discR, center = discCenter)
                drawCircle(
                    brush = Brush.sweepGradient(
                        colors = listOf(
                            AnnualChampagne.copy(alpha = 0.42f),
                            Color.Transparent,
                            AnnualIceBright.copy(alpha = 0.28f),
                            Color.Transparent,
                            AnnualChampagne.copy(alpha = 0.42f)
                        ),
                        center = discCenter
                    ),
                    radius = (discR - 0.8.dp.toPx()).coerceAtLeast(1f),
                    center = discCenter,
                    style = Stroke(width = 1.2.dp.toPx())
                )
                floatArrayOf(0.84f, 0.72f, 0.60f, 0.48f).forEachIndexed { idx, factor ->
                    drawCircle(
                        color = if (idx % 2 == 0) AnnualChampagne.copy(alpha = 0.18f)
                        else Color.White.copy(alpha = 0.08f),
                        radius = (discR * factor).coerceAtLeast(1f),
                        center = discCenter,
                        style = Stroke(width = 0.7.dp.toPx())
                    )
                }
                drawCircle(
                    brush = Brush.linearGradient(
                        colors = listOf(AnnualChampagneBright, AnnualChampagneDeep)
                    ),
                    radius = 25.dp.toPx().coerceAtLeast(1f),
                    center = discCenter
                )
                drawCircle(
                    color = AnnualObsidian,
                    radius = 5.5.dp.toPx().coerceAtLeast(1f),
                    center = discCenter
                )
            }

            Box(
                modifier = Modifier
                    .align(Alignment.CenterStart)
                    .padding(start = 10.dp)
                    .size(176.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .border(
                        width = 0.8.dp,
                        brush = Brush.linearGradient(
                            listOf(
                                AnnualChampagneBright.copy(alpha = 0.55f),
                                Color.White.copy(alpha = 0.18f)
                            )
                        ),
                        shape = RoundedCornerShape(14.dp)
                    )
                    .background(AnnualObsidianDeep),
                contentAlignment = Alignment.Center
            ) {
                if (!leadTrack?.coverUrl.isNullOrBlank()) {
                    AlbumArtwork(
                        url = leadTrack?.coverUrl,
                        contentDescription = leadTrack?.title,
                        size = 176.dp,
                        cornerRadius = 14.dp
                    )
                } else {
                    Text(
                        text = "${report.year}",
                        style = MaterialTheme.typography.headlineLarge.copy(
                            fontFamily = FontFamily.Serif,
                            fontWeight = FontWeight.Bold
                        ),
                        color = AnnualChampagne.copy(alpha = 0.55f)
                    )
                }
                if (leadTrack != null && currentTrackId == leadTrack.id && isPlaying) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(10.dp)
                            .clip(CircleShape)
                            .background(AnnualObsidian.copy(alpha = 0.84f))
                            .border(0.8.dp, AnnualChampagne.copy(alpha = 0.75f), CircleShape)
                            .padding(7.dp)
                    ) {
                        MiniEqualizerIndicator(isPlaying = true, color = AnnualChampagneBright)
                    }
                }
            }
        }

        Spacer(Modifier.height(18.dp))

        // Oversized clean metallic-gradient duration + poetic metaphor
        Row(
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(7.dp)
        ) {
            Text(
                text = heroNum,
                style = TextStyle(
                    brush = metallicBrush,
                    fontFamily = FontFamily.Serif,
                    fontSize = if (heroNum.length >= 5) 48.sp else 62.sp,
                    lineHeight = 66.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-1.4).sp
                ),
                maxLines = 1
            )
            Text(
                text = heroUnit,
                style = MaterialTheme.typography.titleLarge.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = AnnualChampagne,
                modifier = Modifier.padding(bottom = 9.dp)
            )
        }

        Spacer(Modifier.height(6.dp))

        Text(
            text = metaphor,
            style = MaterialTheme.typography.bodyMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 13.5.sp,
                lineHeight = 20.sp
            ),
            color = AnnualSubInk,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(horizontal = 8.dp)
        )

        Spacer(Modifier.height(26.dp))

        // Frameless 4-Column Typographic Ledger (NO box — crisp 0.6.dp hairlines only!)
        HorizontalDivider(
            thickness = 0.6.dp,
            color = AnnualChampagne.copy(alpha = 0.24f)
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            AnnualFramelessMetricCell("${report.totalPlayCount}", "累计播放", Modifier.weight(1f))
            AnnualVerticalHairline()
            AnnualFramelessMetricCell("${report.uniqueTrackCount}", "年度曲目", Modifier.weight(1f))
            AnnualVerticalHairline()
            AnnualFramelessMetricCell("${report.uniqueArtistCount}", "相遇歌手", Modifier.weight(1f))
            AnnualVerticalHairline()
            AnnualFramelessMetricCell("${report.activeDays}", "活跃天数", Modifier.weight(1f))
        }
        HorizontalDivider(
            thickness = 0.6.dp,
            color = AnnualChampagne.copy(alpha = 0.24f)
        )
    }
}

@Composable
private fun AnnualFramelessMetricCell(
    value: String,
    label: String,
    modifier: Modifier = Modifier,
    valueColor: Color = AnnualIvory
) {
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        Text(
            text = value,
            style = MaterialTheme.typography.titleLarge.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 21.sp,
                fontWeight = FontWeight.Bold
            ),
            color = valueColor,
            maxLines = 1
        )
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall.copy(
                fontSize = 11.sp,
                letterSpacing = 0.4.sp
            ),
            color = AnnualMutedInk,
            maxLines = 1
        )
    }
}

@Composable
private fun AnnualVerticalHairline() {
    Box(
        modifier = Modifier
            .width(0.6.dp)
            .height(26.dp)
            .background(Color.White.copy(alpha = 0.12f))
    )
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 01 — FRAMELESS ANNUAL ARCHETYPE (ZERO BOXES, ZERO OVAL PILLS)
// ─────────────────────────────────────────────────────────────────────────────

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AnnualArchetypeChapter(report: ListeningReport) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        AnnualChapterIndexHeader(
            index = "01",
            englishLabel = "ANNUAL ARCHETYPE"
        )

        Text(
            text = report.persona.title,
            style = MaterialTheme.typography.headlineLarge.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 32.sp,
                lineHeight = 38.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualIvory
        )

        Text(
            text = report.persona.subtitle,
            style = MaterialTheme.typography.bodyMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 14.sp,
                lineHeight = 22.sp
            ),
            color = AnnualChampagne.copy(alpha = 0.92f)
        )

        Spacer(Modifier.height(4.dp))

        // 4–6 Minimalist Editorial Slash Tags with subtle bottom hairline (NO pills, NO boxes!)
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            report.persona.tags.forEach { tag ->
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = "／",
                            style = MaterialTheme.typography.labelMedium.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold
                            ),
                            color = AnnualChampagne
                        )
                        Spacer(Modifier.width(3.dp))
                        Text(
                            text = tag,
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium,
                                letterSpacing = 0.5.sp
                            ),
                            color = AnnualIvory.copy(alpha = 0.88f),
                            maxLines = 1
                        )
                    }
                    Box(
                        modifier = Modifier
                            .width(34.dp)
                            .height(0.6.dp)
                            .background(AnnualChampagne.copy(alpha = 0.30f))
                    )
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 02 — FRAMELESS 12-MONTH PANORAMIC SKYLINE (ZERO TEXT COLLISIONS)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualSkylineChapter(report: ListeningReport) {
    val months = remember(report.monthlyMinutes) {
        List(12) { report.monthlyMinutes.getOrElse(it) { 0 } }
    }
    val maxMonthMin = (months.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()
    val quarters = remember(report.quarterlyMinutes) {
        List(4) { report.quarterlyMinutes.getOrElse(it) { 0 } }
    }
    val maxQuarter = quarters.maxOrNull() ?: 0
    val seasonNames = listOf("春", "夏", "秋", "冬")
    val peakMonth = report.peakMonth
    val peakMinutes = peakMonth?.takeIf { it in 1..12 }?.let { months[it - 1] } ?: 0

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        AnnualChapterIndexHeader(
            index = "02",
            englishLabel = "TWELVE MONTHS"
        )

        // Full-width title on its own row
        Text(
            text = "年度十二月声景",
            style = MaterialTheme.typography.headlineSmall.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 26.sp,
                lineHeight = 32.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualIvory
        )

        // Dedicated clean subtitle line on its own row (NEVER competes horizontally with title!)
        Text(
            text = buildAnnotatedString {
                if (peakMonth != null && peakMinutes > 0) {
                    append("高光时刻落在 ")
                    withStyle(
                        SpanStyle(
                            color = AnnualChampagneBright,
                            fontWeight = FontWeight.Bold
                        )
                    ) {
                        append("$peakMonth 月")
                    }
                    append(" · 累计聆听 $peakMinutes 分钟")
                } else {
                    append("十二月声景轨迹 · 等待你的年度高光月份")
                }
            },
            style = MaterialTheme.typography.bodyMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 13.5.sp,
                lineHeight = 20.sp
            ),
            color = AnnualSubInk
        )

        Spacer(Modifier.height(6.dp))

        // Full-width Edge-to-Edge 12-Month Skyline (strictly equal bar widths + non-clipping floating peak label)
        val peakBarHeightDp = if (peakMonth != null && peakMinutes > 0) {
            ((peakMinutes / maxMonthMin) * 102f).coerceIn(14f, 102f).dp
        } else {
            0.dp
        }

        Column(modifier = Modifier.fillMaxWidth()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(148.dp)
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxSize(),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalAlignment = Alignment.Bottom
                ) {
                    for (m in 1..12) {
                        val mins = months[m - 1]
                        val isPeak = m == peakMonth && mins > 0
                        val barHeightDp = if (mins > 0) {
                            ((mins / maxMonthMin) * 102f).coerceIn(14f, 102f).dp
                        } else {
                            5.dp
                        }
                        val pillarBrush = when {
                            isPeak -> Brush.verticalGradient(
                                colors = listOf(AnnualChampagneBright, AnnualChampagne, AnnualChampagneDeep)
                            )
                            mins > 0 -> Brush.verticalGradient(
                                colors = listOf(AnnualGlacierCyan, AnnualCobalt)
                            )
                            else -> Brush.verticalGradient(
                                colors = listOf(
                                    Color.White.copy(alpha = 0.16f),
                                    Color.White.copy(alpha = 0.07f)
                                )
                            )
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Bottom
                        ) {
                            if (isPeak) {
                                Canvas(modifier = Modifier.size(10.dp)) {
                                    if (size.width <= 0f || size.height <= 0f) return@Canvas
                                    val center = Offset(size.width / 2f, size.height / 2f)
                                    val glowR = (size.minDimension / 2f).coerceAtLeast(1f)
                                    drawCircle(
                                        brush = Brush.radialGradient(
                                            colors = listOf(
                                                AnnualChampagneBright.copy(alpha = 0.72f),
                                                Color.Transparent
                                            ),
                                            center = center,
                                            radius = glowR
                                        ),
                                        center = center,
                                        radius = glowR
                                    )
                                    drawCircle(
                                        color = AnnualChampagneBright,
                                        radius = 2.2.dp.toPx().coerceAtLeast(1f),
                                        center = center
                                    )
                                }
                                Spacer(Modifier.height(3.dp))
                            }

                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(0.58f)
                                    .height(barHeightDp)
                                    .clip(RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp))
                                    .background(pillarBrush)
                            )
                        }
                    }
                }

                // Floating peak value label placed in full-width overlay so all 12 bars stay equal width & zero clipping!
                if (peakMonth != null && peakMonth in 1..12 && peakMinutes > 0) {
                    val peakLabel = formatQuarterMinutesLabel(peakMinutes)
                    Layout(
                        content = {
                            Text(
                                text = peakLabel,
                                style = MaterialTheme.typography.labelSmall.copy(
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.Bold
                                ),
                                color = AnnualChampagneBright,
                                maxLines = 1,
                                softWrap = false
                            )
                        },
                        modifier = Modifier.fillMaxSize()
                    ) { measurables, constraints ->
                        val placeable = measurables.first().measure(
                            constraints.copy(minWidth = 0, minHeight = 0)
                        )
                        val w = constraints.maxWidth
                        val h = constraints.maxHeight
                        val gapPx = 4.dp.toPx()
                        val colW = (w - gapPx * 11f) / 12f
                        val peakCenterX = (peakMonth - 1) * (colW + gapPx) + colW / 2f
                        val x = (peakCenterX - placeable.width / 2f)
                            .toInt()
                            .coerceIn(0, (w - placeable.width).coerceAtLeast(0))
                        val peakCrownTopFromBottomPx = (peakBarHeightDp + 16.dp).roundToPx()
                        val y = (h - peakCrownTopFromBottomPx - placeable.height)
                            .coerceIn(0, (h - placeable.height).coerceAtLeast(0))
                        layout(w, h) {
                            placeable.placeRelative(x, y)
                        }
                    }
                }
            }

            // Crisp hairline axis baseline
            HorizontalDivider(
                thickness = 0.6.dp,
                color = Color.White.copy(alpha = 0.14f)
            )
            Spacer(Modifier.height(7.dp))

            // Clean numeric x-axis labels 1..12 aligned 1:1 with the 12 bars above
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                for (m in 1..12) {
                    val isPeak = m == peakMonth && months[m - 1] > 0
                    Text(
                        text = "$m",
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 10.sp,
                            fontWeight = if (isPeak) FontWeight.Bold else FontWeight.Normal
                        ),
                        color = if (isPeak) AnnualChampagneBright else AnnualMutedInk,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        modifier = Modifier.weight(1f)
                    )
                }
            }

            // Dedicated right-aligned micro unit cue below 1..12 (zero tick shift!)
            Text(
                text = "月",
                style = MaterialTheme.typography.labelSmall.copy(fontSize = 9.sp),
                color = AnnualMutedInk.copy(alpha = 0.72f),
                textAlign = TextAlign.End,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 2.dp)
            )
        }

        Spacer(Modifier.height(6.dp))

        // Frameless 4-Season Horizontal Ledger (春 / 夏 / 秋 / 冬 separated by thin vertical hairlines)
        Column(modifier = Modifier.fillMaxWidth()) {
            HorizontalDivider(thickness = 0.6.dp, color = Color.White.copy(alpha = 0.12f))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 13.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                quarters.forEachIndexed { idx, mins ->
                    if (idx > 0) AnnualVerticalHairline()
                    val isLead = mins > 0 && mins == maxQuarter
                    Column(
                        modifier = Modifier.weight(1f),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(3.dp)
                    ) {
                        Text(
                            text = seasonNames[idx],
                            style = MaterialTheme.typography.labelSmall.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 11.sp
                            ),
                            color = if (isLead) AnnualChampagne else AnnualMutedInk
                        )
                        Text(
                            text = formatQuarterMinutesLabel(mins),
                            style = MaterialTheme.typography.titleMedium.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Bold
                            ),
                            color = if (isLead) AnnualChampagneBright else AnnualSubInk,
                            maxLines = 1
                        )
                    }
                }
            }
            HorizontalDivider(thickness = 0.6.dp, color = Color.White.copy(alpha = 0.12f))
        }

        // Whisper-thin Multi-Platform Segmented Ribbon + Rhythm Metadata
        if (report.platformShares.isNotEmpty() || report.peakHourLabel != null || report.longestStreakDays > 0) {
            val segmentColors = listOf(
                AnnualGlacierCyan,
                AnnualChampagne,
                AnnualCobalt,
                AnnualPrismViolet,
                AnnualIvory.copy(alpha = 0.70f)
            )
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                if (report.platformShares.isNotEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(3.5.dp)
                            .clip(RoundedCornerShape(2.dp))
                            .background(Color.White.copy(alpha = 0.08f)),
                        horizontalArrangement = Arrangement.spacedBy(2.dp)
                    ) {
                        report.platformShares.take(5).forEachIndexed { idx, share ->
                            Box(
                                modifier = Modifier
                                    .weight(share.ratio.coerceAtLeast(0.05f))
                                    .fillMaxHeight()
                                    .background(segmentColors[idx % segmentColors.size])
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        report.platformShares.take(3).forEachIndexed { idx, share ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp)
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(5.dp)
                                        .clip(CircleShape)
                                        .background(segmentColors[idx % segmentColors.size])
                                )
                                Text(
                                    text = "${share.label} ${(share.ratio * 100).toInt()}%",
                                    style = MaterialTheme.typography.labelSmall.copy(fontSize = 10.5.sp),
                                    color = AnnualSubInk,
                                    maxLines = 1
                                )
                            }
                        }
                    }
                }

                val rhythmBits = buildList {
                    report.peakHourLabel?.let { add("高峰节律 · $it") }
                    if (report.longestStreakDays > 0) add("最长连听 ${report.longestStreakDays} 天")
                }
                if (rhythmBits.isNotEmpty()) {
                    Text(
                        text = rhythmBits.joinToString("   ·   "),
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp
                        ),
                        color = AnnualMutedInk
                    )
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 03 — SONG OF THE YEAR #01 MAGAZINE SPREAD & FRAMELESS TOP 5
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualTopTracksChapter(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    val tracks = report.topTracks.take(5)
    val songOfYear = tracks.firstOrNull() ?: return
    val runners = tracks.drop(1)
    val maxListened = songOfYear.listenedMs.coerceAtLeast(1L)
    val isHeroCurrent = currentTrackId == songOfYear.track.id

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        AnnualChapterIndexHeader(
            index = "03",
            englishLabel = "SONG OF THE YEAR"
        )

        Text(
            text = "年度之歌",
            style = MaterialTheme.typography.headlineSmall.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 26.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualIvory
        )

        // Frameless #01 Magazine Spread (108.dp cover + giant translucent #01 watermark + play button)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clickable { onPlayTrack(songOfYear.track) }
                .padding(vertical = 4.dp)
        ) {
            Text(
                text = "#01",
                style = MaterialTheme.typography.displayMedium.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 58.sp,
                    lineHeight = 58.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = AnnualChampagne.copy(alpha = 0.11f),
                modifier = Modifier.align(Alignment.TopEnd)
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(108.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .border(0.7.dp, AnnualChampagne.copy(alpha = 0.42f), RoundedCornerShape(10.dp))
                        .background(AnnualObsidianDeep)
                ) {
                    AlbumArtwork(
                        url = songOfYear.track.coverUrl,
                        contentDescription = songOfYear.track.title,
                        size = 108.dp,
                        cornerRadius = 10.dp
                    )
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(5.dp)
                ) {
                    Text(
                        text = songOfYear.track.title,
                        style = MaterialTheme.typography.titleLarge.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 21.sp,
                            lineHeight = 26.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = AnnualIvory,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = songOfYear.track.artist,
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 13.sp),
                        color = AnnualSubInk,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "这一年循环 ${songOfYear.playCount} 次 · 陪伴你 ${formatMonthlyDurationCn(songOfYear.listenedMs)}",
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 12.sp
                        ),
                        color = AnnualChampagne,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }

                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .border(0.9.dp, AnnualChampagne.copy(alpha = 0.72f), CircleShape),
                    contentAlignment = Alignment.Center
                ) {
                    if (isHeroCurrent && isPlaying) {
                        MiniEqualizerIndicator(isPlaying = true, color = AnnualChampagneBright)
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.PlayArrow,
                            contentDescription = "播放年度之歌",
                            tint = AnnualChampagneBright,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }
        }

        // Ranks #02–#05 Frameless Editorial List separated ONLY by 0.5.dp hairlines
        if (runners.isNotEmpty()) {
            Column(modifier = Modifier.fillMaxWidth()) {
                runners.forEachIndexed { idx, stat ->
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = Color.White.copy(alpha = 0.11f)
                    )
                    AnnualFramelessTrackRow(
                        rank = idx + 2,
                        stat = stat,
                        ratio = (stat.listenedMs.toFloat() / maxListened.toFloat()).coerceIn(0.10f, 1f),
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
private fun AnnualFramelessTrackRow(
    rank: Int,
    stat: RankedTrackStat,
    ratio: Float,
    isCurrent: Boolean,
    isPlaying: Boolean,
    onClick: () -> Unit
) {
    val trailingCaption = if (stat.completedPlayCount > 0) {
        "完播 ${stat.completedPlayCount} 次"
    } else {
        formatMonthlyDurationCn(stat.listenedMs)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = String.format(Locale.US, "%02d", rank),
            style = MaterialTheme.typography.titleMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualChampagne,
            modifier = Modifier.width(24.dp)
        )

        Box(
            modifier = Modifier
                .size(46.dp)
                .clip(RoundedCornerShape(7.dp))
                .border(0.6.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(7.dp))
        ) {
            AlbumArtwork(
                url = stat.track.coverUrl,
                contentDescription = stat.track.title,
                size = 46.dp,
                cornerRadius = 7.dp
            )
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Text(
                text = stat.track.title,
                style = MaterialTheme.typography.bodyLarge.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = if (isCurrent) AnnualGlacierCyan else AnnualIvory,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = stat.track.artist,
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp),
                color = AnnualSubInk,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(2.dp)
                    .background(Color.White.copy(alpha = 0.08f))
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(ratio)
                        .fillMaxHeight()
                        .background(
                            Brush.horizontalGradient(listOf(AnnualGlacierCyan, AnnualChampagne))
                        )
                )
            }
        }

        if (isCurrent && isPlaying) {
            MiniEqualizerIndicator(isPlaying = true, color = AnnualChampagneBright)
        } else {
            Text(
                text = trailingCaption,
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 11.5.sp
                ),
                color = AnnualSubInk,
                maxLines = 1
            )
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 04 — ARTIST OF THE YEAR PORTRAIT & FRAMELESS TOP 5
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualTopArtistsChapter(report: ListeningReport) {
    val lead = report.topArtists.firstOrNull() ?: return
    val runners = report.topArtists.drop(1).take(4)
    val totalArtistMs = report.topArtists.sumOf { it.listenedMs }
        .coerceAtLeast(report.totalListenedMs)
        .coerceAtLeast(1L)
    val leadMs = lead.listenedMs.coerceAtLeast(1L)
    val leadSharePct = ((lead.listenedMs.toFloat() / totalArtistMs.toFloat()) * 100f).coerceIn(0f, 100f)

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        AnnualChapterIndexHeader(
            index = "04",
            englishLabel = "ARTIST OF THE YEAR"
        )

        Text(
            text = "年度挚爱歌手",
            style = MaterialTheme.typography.headlineSmall.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 26.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualIvory
        )

        // Frameless #01 Portrait: 84.dp circular artist cover + single thin champagne orbit ring
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(18.dp)
        ) {
            Box(
                modifier = Modifier.size(84.dp),
                contentAlignment = Alignment.Center
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    if (size.width <= 0f || size.height <= 0f) return@Canvas
                    val center = Offset(size.width / 2f, size.height / 2f)
                    val ringR = (size.minDimension / 2f - 1.dp.toPx()).coerceAtLeast(1f)
                    drawCircle(
                        color = AnnualChampagne.copy(alpha = 0.72f),
                        radius = ringR,
                        center = center,
                        style = Stroke(width = 1.dp.toPx())
                    )
                }
                Box(
                    modifier = Modifier
                        .size(74.dp)
                        .clip(CircleShape)
                        .background(AnnualObsidianDeep)
                ) {
                    AlbumArtwork(
                        url = lead.coverUrl,
                        contentDescription = lead.name,
                        size = 74.dp,
                        cornerRadius = 37.dp
                    )
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(5.dp)
            ) {
                Text(
                    text = lead.name,
                    style = MaterialTheme.typography.headlineSmall.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 26.sp,
                        lineHeight = 31.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = AnnualIvory,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                Text(
                    text = buildAnnotatedString {
                        append("占年度聆听 ")
                        withStyle(
                            SpanStyle(
                                color = AnnualChampagneBright,
                                fontWeight = FontWeight.Bold
                            )
                        ) {
                            append(String.format(Locale.US, "%.1f%%", leadSharePct))
                        }
                        if (lead.topTrackTitle.isNotBlank()) {
                            append(" · 代表伴听《${lead.topTrackTitle}》")
                        }
                    },
                    style = MaterialTheme.typography.bodySmall.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 12.5.sp,
                        lineHeight = 19.sp
                    ),
                    color = AnnualSubInk,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )

                Text(
                    text = "${lead.distinctTracks} 首作品 · 播放 ${lead.playCount} 次 · ${formatMonthlyDurationCn(lead.listenedMs)}",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 10.5.sp
                    ),
                    color = AnnualMutedInk,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }

        // Ranks #02–#05 Frameless Typographic Rows separated by 0.5.dp hairlines
        if (runners.isNotEmpty()) {
            Column(modifier = Modifier.fillMaxWidth()) {
                runners.forEachIndexed { idx, artist ->
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = Color.White.copy(alpha = 0.11f)
                    )
                    AnnualFramelessArtistRow(
                        rank = idx + 2,
                        artist = artist,
                        ratio = (artist.listenedMs.toFloat() / leadMs.toFloat()).coerceIn(0.12f, 1f)
                    )
                }
            }
        }
    }
}

@Composable
private fun AnnualFramelessArtistRow(
    rank: Int,
    artist: RankedArtistStat,
    ratio: Float
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = String.format(Locale.US, "%02d", rank),
            style = MaterialTheme.typography.labelMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 13.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualChampagne,
            modifier = Modifier.width(24.dp)
        )
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .border(0.6.dp, AnnualChampagne.copy(alpha = 0.36f), CircleShape)
        ) {
            AlbumArtwork(
                url = artist.coverUrl,
                contentDescription = artist.name,
                size = 34.dp,
                cornerRadius = 17.dp
            )
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(5.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = artist.name,
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = AnnualIvory,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "${artist.playCount} 次 · ${formatMonthlyCompactDurationEn(artist.listenedMs)}",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp
                    ),
                    color = AnnualSubInk
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(2.dp)
                    .background(Color.White.copy(alpha = 0.08f))
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(ratio)
                        .fillMaxHeight()
                        .background(
                            Brush.horizontalGradient(listOf(AnnualChampagne, AnnualGlacierCyan))
                        )
                )
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 05 — MIDNIGHT SOUL SONG & FRAMELESS ARCHIVE LEDGER
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualMidnightAndArchiveChapter(
    report: ListeningReport,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(24.dp)
    ) {
        // Moonlit Frameless Spread for Late Night Track
        report.lateNightTrack?.let { late ->
            val isLateCurrent = currentTrackId == late.track.id
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                AnnualChapterIndexHeader(
                    index = "05",
                    englishLabel = "MIDNIGHT ECHO"
                )

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onPlayTrack(late.track) }
                ) {
                    // Atmospheric moonlit radial wash & subtle star points (NO boxed frame!)
                    Canvas(modifier = Modifier.matchParentSize()) {
                        if (size.width <= 0f || size.height <= 0f) return@Canvas
                        val moonCenter = Offset(size.width * 0.85f, size.height * 0.45f)
                        val moonR = (size.width * 0.46f).coerceAtLeast(1f)
                        drawCircle(
                            brush = Brush.radialGradient(
                                colors = listOf(
                                    AnnualGlacierCyan.copy(alpha = 0.14f),
                                    Color.Transparent
                                ),
                                center = moonCenter,
                                radius = moonR
                            ),
                            center = moonCenter,
                            radius = moonR
                        )
                        listOf(
                            Offset(size.width * 0.78f, 10.dp.toPx()) to 1.4.dp.toPx(),
                            Offset(size.width * 0.88f, 22.dp.toPx()) to 1.1.dp.toPx(),
                            Offset(size.width * 0.94f, 12.dp.toPx()) to 1.5.dp.toPx(),
                            Offset(size.width * 0.70f, 16.dp.toPx()) to 1.0.dp.toPx()
                        ).forEach { (pt, r) ->
                            drawCircle(
                                color = AnnualIceBright.copy(alpha = 0.55f),
                                radius = r.coerceAtLeast(1f),
                                center = pt
                            )
                        }
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(60.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .border(0.7.dp, AnnualGlacierCyan.copy(alpha = 0.45f), RoundedCornerShape(9.dp))
                        ) {
                            AlbumArtwork(
                                url = late.track.coverUrl,
                                contentDescription = late.track.title,
                                size = 60.dp,
                                cornerRadius = 9.dp
                            )
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(3.dp)
                        ) {
                            Text(
                                text = "☾ 深夜灵魂曲",
                                style = MaterialTheme.typography.labelSmall.copy(
                                    fontFamily = FontFamily.Serif,
                                    fontSize = 11.5.sp
                                ),
                                color = AnnualIceBright
                            )
                            Text(
                                text = late.track.title,
                                style = MaterialTheme.typography.titleMedium.copy(
                                    fontFamily = FontFamily.Serif,
                                    fontSize = 17.sp,
                                    fontWeight = FontWeight.Bold
                                ),
                                color = AnnualIvory,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = "${late.track.artist} · 深夜伴听 ${late.playCount} 次",
                                style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp),
                                color = AnnualSubInk,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }

                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .border(0.9.dp, AnnualIceBright.copy(alpha = 0.62f), CircleShape),
                            contentAlignment = Alignment.Center
                        ) {
                            if (isLateCurrent && isPlaying) {
                                MiniEqualizerIndicator(isPlaying = true, color = AnnualIceBright)
                            } else {
                                Icon(
                                    imageVector = Icons.Rounded.PlayArrow,
                                    contentDescription = "播放深夜灵魂曲",
                                    tint = AnnualIceBright,
                                    modifier = Modifier.size(19.dp)
                                )
                            }
                        }
                    }
                }
            }
        }

        // Frameless 4-Column Typographic Archive Ledger between 0.6.dp hairlines
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                text = "ARCHIVE LEDGER  ·  年度曲库典藏",
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 10.sp,
                    letterSpacing = 1.6.sp
                ),
                color = AnnualChampagne.copy(alpha = 0.85f)
            )

            Column(modifier = Modifier.fillMaxWidth()) {
                HorizontalDivider(
                    thickness = 0.6.dp,
                    color = AnnualChampagne.copy(alpha = 0.24f)
                )
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 16.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    AnnualFramelessMetricCell(
                        value = "${report.favoritesCount}",
                        label = "红心收藏",
                        valueColor = AnnualChampagneBright,
                        modifier = Modifier.weight(1f)
                    )
                    AnnualVerticalHairline()
                    AnnualFramelessMetricCell(
                        value = "${report.playlistsCount}",
                        label = "自建歌单",
                        valueColor = AnnualIvory,
                        modifier = Modifier.weight(1f)
                    )
                    AnnualVerticalHairline()
                    AnnualFramelessMetricCell(
                        value = "${report.totalPlaylistTracksCount}",
                        label = "歌单曲目",
                        valueColor = AnnualIvory,
                        modifier = Modifier.weight(1f)
                    )
                    AnnualVerticalHairline()
                    AnnualFramelessMetricCell(
                        value = "${report.downloadsCount}",
                        label = "离线典藏",
                        valueColor = AnnualIceBright,
                        modifier = Modifier.weight(1f)
                    )
                }
                HorizontalDivider(
                    thickness = 0.6.dp,
                    color = AnnualChampagne.copy(alpha = 0.24f)
                )
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHAPTER 06 — DEDICATED ANNUAL POETIC EPILOGUE & FULL LONG-POSTER EXPORT
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualEpilogueChapter(
    report: ListeningReport,
    isExportingPoster: Boolean,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        // Short framing champagne hairline above quotation
        Box(
            modifier = Modifier
                .width(44.dp)
                .height(0.8.dp)
                .background(AnnualChampagne.copy(alpha = 0.55f))
        )

        // Annual-exclusive Persona × Period × Data poetic quotation
        Text(
            text = poeticClosingLineFor(report),
            style = MaterialTheme.typography.titleMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 17.sp,
                lineHeight = 28.sp,
                fontWeight = FontWeight.Normal
            ),
            color = AnnualIvory.copy(alpha = 0.94f),
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(horizontal = 8.dp)
        )

        // Short framing champagne hairline below quotation
        Box(
            modifier = Modifier
                .width(44.dp)
                .height(0.8.dp)
                .background(AnnualChampagne.copy(alpha = 0.55f))
        )

        Text(
            text = "LX PURE  ·  ${report.year}",
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 10.sp,
                letterSpacing = 2.8.sp
            ),
            color = AnnualMutedInk
        )

        Spacer(Modifier.height(4.dp))

        // Sleek Matte Ivory-Champagne Save Long-Poster CTA + Minimalist Share Icon
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(50.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(AnnualMatteIvoryButton)
                    .clickable(enabled = !isExportingPoster) { onSavePoster() },
                contentAlignment = Alignment.Center
            ) {
                Row(
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isExportingPoster) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = AnnualObsidian
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.Download,
                            contentDescription = null,
                            tint = AnnualObsidian,
                            modifier = Modifier.size(17.dp)
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = if (isExportingPoster) "正在镌刻长图…" else "保存年度典藏长图",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = AnnualObsidian,
                        maxLines = 1
                    )
                }
            }

            Box(
                modifier = Modifier
                    .size(50.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .border(0.9.dp, AnnualChampagne.copy(alpha = 0.48f), RoundedCornerShape(12.dp))
                    .clickable(enabled = !isExportingPoster) { onSharePoster() },
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = Icons.Rounded.Share,
                    contentDescription = "分享年度典藏长图",
                    tint = AnnualChampagneBright,
                    modifier = Modifier.size(18.dp)
                )
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// EDITORIAL CHAPTER INDEX HEADER
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AnnualChapterIndexHeader(
    index: String,
    englishLabel: String
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Text(
            text = index,
            style = MaterialTheme.typography.headlineMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 30.sp,
                lineHeight = 32.sp,
                fontWeight = FontWeight.Bold
            ),
            color = AnnualChampagne.copy(alpha = 0.24f)
        )
        Box(
            modifier = Modifier
                .width(18.dp)
                .height(0.6.dp)
                .background(AnnualChampagne.copy(alpha = 0.45f))
        )
        Text(
            text = englishLabel,
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontSize = 10.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = 2.4.sp
            ),
            color = AnnualChampagne.copy(alpha = 0.90f)
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHARED ANNUAL HELPERS (used by Screen + Poster Renderer)
// ─────────────────────────────────────────────────────────────────────────────

internal fun annualPoeticTimeMetaphor(totalListenedMs: Long): String {
    val safeMs = totalListenedMs.coerceAtLeast(0L)
    val hours = safeMs / 3_600_000.0
    val minutes = safeMs / 60_000.0
    return when {
        hours >= 24.0 -> String.format(
            Locale.US,
            "这一年，你在轻雪的旋律里度过了 %.1f 个昼夜",
            hours / 24.0
        )
        minutes >= 42.0 -> "足以伴你完整听完 ${maxOf(1, (minutes / 42.0).toInt())} 张黑胶专辑"
        minutes >= 1.0 -> "每一段停驻的旋律，都在为你铭刻年度声音典藏"
        else -> "轻雪已为你留好扉页，等待今年的第一个音符"
    }
}

internal fun formatQuarterMinutesLabel(mins: Int): String = when {
    mins >= 60 -> String.format(Locale.US, "%.1fh", mins / 60.0)
    mins > 0 -> "${mins}m"
    else -> "0m"
}
