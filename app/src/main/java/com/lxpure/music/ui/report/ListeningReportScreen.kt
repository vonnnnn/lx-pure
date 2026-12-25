package com.lxpure.music.ui.report

import android.app.Activity
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowInsetsControllerCompat
import coil.ImageLoader
import com.lxpure.music.data.repository.LibraryRepository
import com.lxpure.music.domain.model.ListeningReport
import com.lxpure.music.domain.model.ListeningReportPeriod
import com.lxpure.music.domain.model.RankedArtistStat
import com.lxpure.music.domain.model.RankedTrackStat
import com.lxpure.music.domain.model.ReportPosterTheme
import com.lxpure.music.domain.model.Track
import com.lxpure.music.ui.components.AlbumArtwork
import com.lxpure.music.ui.components.MiniEqualizerIndicator
import com.lxpure.music.ui.theme.LocalLxColors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.Year
import java.time.YearMonth
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

@Composable
fun ListeningReportScreen(
    libraryRepository: LibraryRepository,
    imageLoader: ImageLoader,
    currentTrackId: String?,
    isPlaying: Boolean,
    listeningEventsVersion: Int = 0,
    restoreLightSystemBars: Boolean = !LocalLxColors.current.isDark,
    onCheckpointListeningSession: suspend () -> Unit = {},
    onClose: () -> Unit,
    onPlayTrack: (Track, List<Track>) -> Unit,
    onTogglePlayPause: () -> Unit,
    onShowMessage: (String) -> Unit
) {
    val context = LocalContext.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val appIsDark = LocalLxColors.current.isDark

    val pagerState = rememberPagerState(
        initialPage = ListeningReportPeriod.YEAR.ordinal,
        pageCount = { ListeningReportPeriod.entries.size }
    )
    val selectedPeriod = ListeningReportPeriod.entries[
        pagerState.currentPage.coerceIn(0, ListeningReportPeriod.entries.lastIndex)
    ]
    var selectedTheme by remember(appIsDark) {
        mutableStateOf(if (appIsDark) ReportPosterTheme.GLACIER else ReportPosterTheme.PAPER)
    }
    var reloadNonce by remember { mutableIntStateOf(0) }
    val loadedReports = remember { mutableStateMapOf<ListeningReportPeriod, ListeningReport>() }
    val failedPeriods = remember { mutableStateMapOf<ListeningReportPeriod, Boolean>() }
    var isExportingPoster by remember { mutableStateOf(false) }

    // Keep each page's ScrollState alive across live track-completion refreshes
    val todayScrollState = rememberScrollState()
    val monthScrollState = rememberScrollState()
    val yearScrollState = rememberScrollState()

    val activeReport = loadedReports[selectedPeriod]
    val spec = remember(selectedTheme) { posterPaletteFor(selectedTheme) }
    val chrome = remember(selectedPeriod, spec) {
        resolveEditionChrome(selectedPeriod, spec)
    }

    // Checkpoint once, load visible period first, then silently preload the other 2 periods
    LaunchedEffect(listeningEventsVersion, reloadNonce) {
        val visiblePeriod = ListeningReportPeriod.entries[
            pagerState.currentPage.coerceIn(0, ListeningReportPeriod.entries.lastIndex)
        ]
        val orderedPeriods = listOf(visiblePeriod) + ListeningReportPeriod.entries
            .filter { it != visiblePeriod }
            .sortedBy { abs(it.ordinal - visiblePeriod.ordinal) }

        try {
            onCheckpointListeningSession()
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            // Checkpoint is best-effort; proceed to read persisted ledger
        }

        for (period in orderedPeriods) {
            failedPeriods[period] = false
            try {
                val fetched = libraryRepository.loadListeningReport(period)
                loadedReports[period] = fetched
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                if (loadedReports[period] == null) {
                    failedPeriods[period] = true
                }
            }
        }
    }

    DisposableEffect(view, chrome.isLightStatusBars, chrome.isLightNavBars, restoreLightSystemBars) {
        val window = (view.context as? Activity)?.window
        if (window != null) {
            WindowInsetsControllerCompat(window, view).apply {
                isAppearanceLightStatusBars = chrome.isLightStatusBars
                isAppearanceLightNavigationBars = chrome.isLightNavBars
            }
        }
        onDispose {
            val disposeWindow = (view.context as? Activity)?.window ?: return@onDispose
            WindowInsetsControllerCompat(disposeWindow, view).apply {
                isAppearanceLightStatusBars = restoreLightSystemBars
                isAppearanceLightNavigationBars = restoreLightSystemBars
            }
        }
    }

    val animatedBg by animateColorAsState(
        targetValue = chrome.bg,
        animationSpec = tween(durationMillis = 260),
        label = "journalCanvasBg"
    )

    fun triggerSavePoster(report: ListeningReport, theme: ReportPosterTheme) {
        if (isExportingPoster) return
        scope.launch {
            isExportingPoster = true
            try {
                ListeningReportPosterRenderer.savePosterToGallery(context, imageLoader, report, theme)
                    .onSuccess { res ->
                        onShowMessage(res.displayMessage)
                        if (!res.savedToGallery && res.fallbackFile != null) {
                            runCatching {
                                context.startActivity(
                                    ListeningReportPosterRenderer.buildShareIntentForFile(context, res.fallbackFile, report)
                                )
                            }
                        }
                    }
                    .onFailure { err ->
                        onShowMessage("长图生成失败：${err.message ?: "请稍后重试"}")
                    }
            } finally {
                isExportingPoster = false
            }
        }
    }

    fun triggerSharePoster(report: ListeningReport, theme: ReportPosterTheme) {
        if (isExportingPoster) return
        scope.launch {
            isExportingPoster = true
            try {
                ListeningReportPosterRenderer.buildShareIntent(context, imageLoader, report, theme)
                    .onSuccess { intent ->
                        runCatching { context.startActivity(intent) }
                            .onFailure { onShowMessage("未找到可分享的应用") }
                    }
                    .onFailure { err ->
                        onShowMessage("分享长图生成失败：${err.message ?: "请稍后重试"}")
                    }
            } finally {
                isExportingPoster = false
            }
        }
    }

    val dateStamp = remember(selectedPeriod, activeReport?.year) {
        val today = LocalDate.now()
        if (activeReport != null) {
            formatReportDateRange(activeReport, today)
        } else {
            when (selectedPeriod) {
                ListeningReportPeriod.YEAR -> String.format(Locale.US, "%04d.01.01 — %02d.%02d", today.year, today.monthValue, today.dayOfMonth)
                ListeningReportPeriod.MONTH -> String.format(Locale.US, "%04d.%02d.01 — %02d.%02d", today.year, today.monthValue, today.monthValue, today.dayOfMonth)
                ListeningReportPeriod.TODAY -> String.format(Locale.US, "%04d.%02d.%02d", today.year, today.monthValue, today.dayOfMonth)
            }
        }
    }

    // Consume all pointer input so zero clicks or swipes leak to underlying Library/MiniPlayer
    Surface(
        modifier = Modifier
            .fillMaxSize()
            .pointerInput(Unit) {},
        color = animatedBg
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(animatedBg)
                .statusBarsPadding()
        ) {
            // Docked Architectural Top Masthead (ZERO oval capsule, dynamically adapts to active edition!)
            JournalTopMasthead(
                selectedPeriod = selectedPeriod,
                dateStamp = dateStamp,
                topTrack = activeReport?.topTracks?.firstOrNull()?.track,
                allTopTracks = activeReport?.topTracks?.map { it.track }.orEmpty(),
                canShare = activeReport?.hasData == true && !isExportingPoster,
                currentTrackId = currentTrackId,
                isPlaying = isPlaying,
                chrome = chrome,
                onClose = onClose,
                onSelectPeriod = { targetPeriod ->
                    scope.launch {
                        pagerState.animateScrollToPage(targetPeriod.ordinal)
                    }
                },
                onToggleBgm = { topTrack, queue ->
                    if (currentTrackId == topTrack.id) onTogglePlayPause()
                    else onPlayTrack(topTrack, queue)
                },
                onQuickShare = {
                    activeReport?.takeIf { it.hasData }?.let { report ->
                        triggerSharePoster(report, selectedTheme)
                    }
                }
            )

            // Body container strictly below masthead horizon hairline — smooth horizontal swipe pager
            HorizontalPager(
                state = pagerState,
                beyondViewportPageCount = 2,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .clipToBounds()
            ) { pageIndex ->
                val pagePeriod = ListeningReportPeriod.entries[pageIndex]
                val pageReport = loadedReports[pagePeriod]
                val pageFailed = failedPeriods[pagePeriod] == true
                val pageChrome = remember(pagePeriod, spec) {
                    resolveEditionChrome(pagePeriod, spec)
                }

                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(pageChrome.bg)
                ) {
                    when {
                        pageReport == null && pageFailed -> {
                            JournalLoadErrorState(
                                chrome = pageChrome,
                                onRetry = {
                                    failedPeriods[pagePeriod] = false
                                    reloadNonce++
                                }
                            )
                        }

                        pageReport == null -> {
                            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(12.dp)
                                ) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(26.dp),
                                        strokeWidth = 2.2.dp,
                                        color = pageChrome.accent
                                    )
                                    Text(
                                        text = when (pagePeriod) {
                                            ListeningReportPeriod.MONTH -> "正在压制你的黑胶手账…"
                                            ListeningReportPeriod.YEAR -> "正在镌刻你的年度典藏…"
                                            ListeningReportPeriod.TODAY -> "正在整理你的聆听手账…"
                                        },
                                        style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Serif),
                                        color = pageChrome.inkSub
                                    )
                                }
                            }
                        }

                        !pageReport.hasData -> {
                            JournalEmptyState(
                                period = pageReport.period,
                                chrome = pageChrome,
                                onJumpToYear = {
                                    scope.launch {
                                        pagerState.animateScrollToPage(ListeningReportPeriod.YEAR.ordinal)
                                    }
                                }
                            )
                        }

                        else -> {
                            val playFromReport: (Track) -> Unit = { track ->
                                val tracks = buildList {
                                    if (pageReport.topTracks.none { it.track.id == track.id }) add(track)
                                    addAll(pageReport.topTracks.map { it.track })
                                }
                                if (currentTrackId == track.id) onTogglePlayPause()
                                else onPlayTrack(track, tracks)
                            }
                            when (pageReport.period) {
                                ListeningReportPeriod.TODAY -> {
                                    JournalVerticalBody(
                                        report = pageReport,
                                        selectedTheme = selectedTheme,
                                        spec = spec,
                                        currentTrackId = currentTrackId,
                                        isPlaying = isPlaying,
                                        isExportingPoster = isExportingPoster,
                                        onSelectTheme = { selectedTheme = it },
                                        onPlayTrack = playFromReport,
                                        onSavePoster = { triggerSavePoster(pageReport, selectedTheme) },
                                        onSharePoster = { triggerSharePoster(pageReport, selectedTheme) },
                                        scrollState = todayScrollState
                                    )
                                }

                                ListeningReportPeriod.MONTH -> {
                                    MonthlyEditorialBody(
                                        report = pageReport,
                                        currentTrackId = currentTrackId,
                                        isPlaying = isPlaying,
                                        isExportingPoster = isExportingPoster,
                                        onPlayTrack = playFromReport,
                                        onSavePoster = { triggerSavePoster(pageReport, selectedTheme) },
                                        onSharePoster = { triggerSharePoster(pageReport, selectedTheme) },
                                        scrollState = monthScrollState
                                    )
                                }

                                ListeningReportPeriod.YEAR -> {
                                    AnnualReplayBody(
                                        report = pageReport,
                                        currentTrackId = currentTrackId,
                                        isPlaying = isPlaying,
                                        isExportingPoster = isExportingPoster,
                                        onPlayTrack = playFromReport,
                                        onSavePoster = { triggerSavePoster(pageReport, selectedTheme) },
                                        onSharePoster = { triggerSharePoster(pageReport, selectedTheme) },
                                        scrollState = yearScrollState
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private data class ReportEditionChrome(
    val bg: Color,
    val ink: Color,
    val inkSub: Color,
    val inkMuted: Color,
    val accent: Color,
    val iconButtonBg: Color,
    val iconButtonBorder: Color,
    val dividerColor: Color,
    val ctaBg: Color,
    val ctaText: Color,
    val isLightStatusBars: Boolean,
    val isLightNavBars: Boolean
)

private fun resolveEditionChrome(
    period: ListeningReportPeriod,
    todaySpec: PosterPaletteSpec
): ReportEditionChrome = when (period) {
    ListeningReportPeriod.TODAY -> ReportEditionChrome(
        bg = Color(todaySpec.bg),
        ink = Color(todaySpec.ink),
        inkSub = Color(todaySpec.inkSub),
        inkMuted = Color(todaySpec.inkMuted),
        accent = Color(todaySpec.accent),
        iconButtonBg = Color(todaySpec.cardBg),
        iconButtonBorder = Color(todaySpec.blueprintStroke).copy(alpha = 0.45f),
        dividerColor = Color(todaySpec.blueprintStroke).copy(alpha = 0.38f),
        ctaBg = Color(todaySpec.heroCard),
        ctaText = Color(todaySpec.heroText),
        isLightStatusBars = todaySpec.isLightCanvas,
        isLightNavBars = todaySpec.isLightCanvas
    )

    ListeningReportPeriod.MONTH -> ReportEditionChrome(
        bg = MonthlySkyBlue,
        ink = MonthlyInk,
        inkSub = MonthlyInk.copy(alpha = 0.72f),
        inkMuted = MonthlyInk.copy(alpha = 0.52f),
        accent = MonthlyInk,
        iconButtonBg = MonthlyInk.copy(alpha = 0.08f),
        iconButtonBorder = MonthlyInk.copy(alpha = 0.32f),
        dividerColor = MonthlyInk.copy(alpha = 0.18f),
        ctaBg = MonthlyInk,
        ctaText = Color.White,
        isLightStatusBars = true,
        isLightNavBars = true
    )

    ListeningReportPeriod.YEAR -> ReportEditionChrome(
        bg = AnnualObsidian,
        ink = AnnualIvory,
        inkSub = AnnualSubInk,
        inkMuted = AnnualMutedInk,
        accent = AnnualChampagne,
        iconButtonBg = AnnualGlassFill,
        iconButtonBorder = AnnualChampagne.copy(alpha = 0.38f),
        dividerColor = AnnualChampagne.copy(alpha = 0.16f),
        ctaBg = AnnualChampagne,
        ctaText = AnnualObsidian,
        isLightStatusBars = false,
        isLightNavBars = false
    )
}

// ─────────────────────────────────────────────────────────────────────────────
// 1. DOCKED ARCHITECTURAL TOP MASTHEAD (Borderless Serif Tabs + Horizon Rule)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun JournalTopMasthead(
    selectedPeriod: ListeningReportPeriod,
    dateStamp: String,
    topTrack: Track?,
    allTopTracks: List<Track>,
    canShare: Boolean,
    currentTrackId: String?,
    isPlaying: Boolean,
    chrome: ReportEditionChrome,
    onClose: () -> Unit,
    onSelectPeriod: (ListeningReportPeriod) -> Unit,
    onToggleBgm: (Track, List<Track>) -> Unit,
    onQuickShare: () -> Unit
) {
    val ink = chrome.ink
    val inkMuted = chrome.inkMuted
    val accent = chrome.accent
    val buttonBg = chrome.iconButtonBg
    val buttonBorder = chrome.iconButtonBorder

    Column(modifier = Modifier.fillMaxWidth()) {
        // Row 1: Back + Serif Title on left · subtle circular BGM & Share icons on right
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 6.dp, end = 16.dp, top = 6.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.ArrowBack,
                        contentDescription = "返回",
                        tint = ink,
                        modifier = Modifier.size(22.dp)
                    )
                }
                Text(
                    text = "聆听报告",
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = ink
                )
            }

            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                if (topTrack != null) {
                    val isBgmPlaying = currentTrackId == topTrack.id && isPlaying
                    Surface(
                        onClick = { onToggleBgm(topTrack, allTopTracks) },
                        shape = CircleShape,
                        color = buttonBg,
                        border = BorderStroke(
                            0.8.dp,
                            if (isBgmPlaying) accent.copy(alpha = 0.85f) else buttonBorder
                        ),
                        modifier = Modifier.size(34.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            if (isBgmPlaying) {
                                MiniEqualizerIndicator(isPlaying = true, color = accent)
                            } else {
                                Icon(
                                    imageVector = Icons.Rounded.MusicNote,
                                    contentDescription = "播放主打曲",
                                    tint = accent,
                                    modifier = Modifier.size(16.dp)
                                )
                            }
                        }
                    }
                }

                Surface(
                    onClick = { if (canShare) onQuickShare() },
                    shape = CircleShape,
                    color = buttonBg,
                    border = BorderStroke(0.8.dp, buttonBorder),
                    modifier = Modifier.size(34.dp)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(
                            imageVector = Icons.Rounded.Share,
                            contentDescription = "分享聆听报告",
                            tint = if (canShare) ink else inkMuted,
                            modifier = Modifier.size(15.dp)
                        )
                    }
                }
            }
        }

        // Row 2: Borderless Editorial Underline Period Switcher + Monospace Date Stamp
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(26.dp),
                verticalAlignment = Alignment.Bottom
            ) {
                ListeningReportPeriod.entries.forEach { period ->
                    val selected = period == selectedPeriod
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = null
                            ) {
                                onSelectPeriod(period)
                            }
                            .padding(top = 6.dp)
                    ) {
                        Text(
                            text = period.label,
                            style = MaterialTheme.typography.titleMedium.copy(
                                fontFamily = if (selected) FontFamily.Serif else FontFamily.SansSerif,
                                fontSize = if (selected) 15.sp else 14.sp,
                                fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium
                            ),
                            color = if (selected) ink else inkMuted
                        )
                        Spacer(Modifier.height(7.dp))
                        Box(
                            modifier = Modifier
                                .width(20.dp)
                                .height(2.dp)
                                .clip(RoundedCornerShape(1.dp))
                                .background(if (selected) accent else Color.Transparent)
                        )
                    }
                }
            }

            Text(
                text = dateStamp,
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Normal
                ),
                color = inkMuted,
                modifier = Modifier.padding(bottom = 8.dp)
            )
        }

        HorizontalDivider(
            thickness = 0.8.dp,
            color = chrome.dividerColor
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. UNIFIED VERTICAL LITERARY JOURNAL BODY
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun JournalVerticalBody(
    report: ListeningReport,
    selectedTheme: ReportPosterTheme,
    spec: PosterPaletteSpec,
    currentTrackId: String?,
    isPlaying: Boolean,
    isExportingPoster: Boolean,
    onSelectTheme: (ReportPosterTheme) -> Unit,
    onPlayTrack: (Track) -> Unit,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit,
    scrollState: ScrollState = rememberScrollState()
) {
    Box(modifier = Modifier.fillMaxSize()) {
        // Deterministic Concentric Ripple Constellation behind top hero & bottom footer
        Canvas(modifier = Modifier.fillMaxSize()) {
            if (size.width <= 0f || size.height <= 0f) return@Canvas
            drawJournalRipples(
                rippleColor = Color(spec.rippleColor),
                centers = listOf(
                    Offset(size.width * 0.22f, 92.dp.toPx()),
                    Offset(size.width * 0.32f, 232.dp.toPx()),
                    Offset(size.width * 0.84f, size.height - 96.dp.toPx())
                )
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(scrollState)
                .navigationBarsPadding()
                .padding(horizontal = 18.dp, vertical = 18.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            // Section A — Asymmetric Split Hero Bento (Orbis Signature)
            AsymmetricHeroBento(
                report = report,
                spec = spec
            )

            // Section B — ◎ 本期画像  PERSONA Blueprint Card
            PersonaBlueprintCard(
                report = report,
                spec = spec
            )

            // Section C — ◎ 一日节律 24H RHYTHM (or ◎ 曲库馆藏 COLLECTION)
            if (report.hasPreciseHourlyData) {
                RhythmBlueprintCard(
                    report = report,
                    spec = spec,
                    currentTrackId = currentTrackId,
                    isPlaying = isPlaying,
                    onPlayTrack = onPlayTrack
                )

                if (report.period == ListeningReportPeriod.YEAR && report.monthlyMinutes.any { it > 0 }) {
                    MonthlyArchiveBlueprintCard(
                        report = report,
                        spec = spec
                    )
                }
            } else {
                CollectionBlueprintCard(
                    report = report,
                    spec = spec
                )
            }

            // Section D — ◎ 相伴作品  SELECTED WORKS (Playable Vinyl-Peeking Track Rows)
            if (report.topTracks.isNotEmpty()) {
                SelectedWorksBlueprintCard(
                    report = report,
                    spec = spec,
                    currentTrackId = currentTrackId,
                    isPlaying = isPlaying,
                    onPlayTrack = onPlayTrack
                )
            }

            // Section E — ◎ 偏爱创作者  FAVORITE ARTISTS
            if (report.topArtists.isNotEmpty()) {
                FavoriteArtistsBlueprintCard(
                    report = report,
                    spec = spec
                )
            }

            // Section F — Poetic Closing Line + 3-Edition Switcher + Export Bar
            Spacer(Modifier.height(4.dp))
            JournalClosingAndExportSection(
                report = report,
                selectedTheme = selectedTheme,
                spec = spec,
                isExportingPoster = isExportingPoster,
                onSelectTheme = onSelectTheme,
                onSavePoster = onSavePoster,
                onSharePoster = onSharePoster
            )
            Spacer(Modifier.height(14.dp))
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION A — ASYMMETRIC SPLIT HERO BENTO
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun AsymmetricHeroBento(
    report: ListeningReport,
    spec: PosterPaletteSpec
) {
    val today = remember { LocalDate.now() }
    val totalMinutesFloat = (report.totalListenedMs / 60_000f).coerceAtLeast(0f)
    val showHours = totalMinutesFloat >= 60f
    val targetPrimary = if (showHours) report.totalListenedMs / 3_600_000f else totalMinutesFloat
    var heroAppeared by remember(report.period) { mutableStateOf(false) }
    LaunchedEffect(report.period) { heroAppeared = true }
    val animatedPrimary by animateFloatAsState(
        targetValue = if (heroAppeared) targetPrimary else 0f,
        animationSpec = tween(durationMillis = 720, easing = FastOutSlowInEasing),
        label = "journalHeroDuration"
    )

    val (heroNum, heroUnit) = remember(animatedPrimary, report.totalListenedMs, showHours, totalMinutesFloat) {
        when {
            showHours && targetPrimary >= 100f -> "${animatedPrimary.toInt()}" to "小时"
            showHours -> String.format(Locale.US, "%.1f", animatedPrimary) to "小时"
            totalMinutesFloat >= 1f -> "${animatedPrimary.toInt()}" to "分钟"
            report.totalListenedMs > 0L -> "${(report.totalListenedMs / 1_000L).coerceAtLeast(1L)}" to "秒"
            else -> "0" to "分钟"
        }
    }

    val thirdPill = if (report.peakHour != null) {
        Triple("高峰时段", String.format(Locale.US, "%02d:00", report.peakHour), "")
    } else {
        Triple("邂逅歌手", "${report.uniqueArtistCount}", " 位")
    }
    val pills = if (report.period == ListeningReportPeriod.TODAY) {
        listOf(
            Triple("今日播放", "${report.totalPlayCount}", " 次"),
            Triple("听过曲目", "${report.uniqueTrackCount}", " 首"),
            thirdPill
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
            thirdPill
        )
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(IntrinsicSize.Min),
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        // Left Column (weight 0.44f): Tinted slab behind 3 staggered floating pills
        Box(modifier = Modifier.weight(0.45f)) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.92f)
                    .height(148.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(spec.leftSlab))
            )
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp),
                verticalArrangement = Arrangement.spacedBy(9.dp)
            ) {
                pills.forEachIndexed { idx, (label, value, suffix) ->
                    FloatingJournalPill(
                        label = label,
                        value = value,
                        suffix = suffix,
                        spec = spec,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(
                                start = if (idx == 1) 14.dp else if (idx == 2) 4.dp else 0.dp,
                                end = if (idx == 0) 6.dp else 0.dp
                            )
                    )
                }
            }
        }

        // Right Glacier-Slate Hero Card (weight 0.55f)
        Surface(
            shape = RoundedCornerShape(18.dp),
            color = Color(spec.heroCard),
            border = BorderStroke(0.8.dp, Color(spec.accent).copy(alpha = 0.25f)),
            modifier = Modifier
                .weight(0.55f)
                .fillMaxHeight()
                .defaultMinSize(minHeight = 208.dp)
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 18.dp, vertical = 18.dp),
                horizontalAlignment = Alignment.End,
                verticalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    text = if (report.period == ListeningReportPeriod.TODAY) "今日聆听" else "聆听报告",
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = Color(spec.heroText)
                )

                val screenWidthDp = LocalConfiguration.current.screenWidthDp.toFloat().coerceAtLeast(320f)
                // Outer horizontal padding = 18dp * 2 = 36dp; Row gap = 12dp; Right card weight = 0.55f; Inner horizontal padding = 18dp * 2 = 36dp
                val rightCardInnerWidthDp = ((screenWidthDp - 48f) * 0.55f - 36f).coerceAtLeast(60f)
                val fontScale = LocalDensity.current.fontScale.coerceAtLeast(0.85f)
                val glyphUnits = heroNum.fold(0f) { acc, ch ->
                    acc + if (ch == '.') 0.38f else 0.70f
                }.coerceAtLeast(1f)
                val numeralFontSize = ((rightCardInnerWidthDp - 4f).coerceAtLeast(60f) / (glyphUnits * fontScale))
                    .coerceIn(28f, 72f)
                    .sp
                Text(
                    text = heroNum,
                    style = MaterialTheme.typography.displayLarge.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = numeralFontSize,
                        lineHeight = numeralFontSize * 1.04f,
                        fontWeight = FontWeight.Bold,
                        shadow = Shadow(
                            color = Color(spec.heroShadow),
                            offset = Offset(4f, 5f),
                            blurRadius = 2f
                        )
                    ),
                    color = Color(spec.heroText),
                    maxLines = 1,
                    softWrap = false
                )

                Text(
                    text = heroUnit,
                    style = MaterialTheme.typography.titleMedium.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = Color(0xFFDCE7F3)
                )
            }
        }
    }
}

@Composable
private fun FloatingJournalPill(
    label: String,
    value: String,
    suffix: String,
    spec: PosterPaletteSpec,
    modifier: Modifier = Modifier
) {
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = Color(spec.floatPillBg),
        border = BorderStroke(0.9.dp, Color(spec.floatPillBorder)),
        modifier = modifier
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 11.dp, vertical = 9.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp)
            ) {
                ConcentricRingDot(color = Color(spec.accent), size = 9.dp)
                Text(
                    text = label,
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Normal
                    ),
                    color = Color(spec.inkSub),
                    maxLines = 1
                )
            }
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                Text(
                    text = value,
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 20.sp,
                        lineHeight = 22.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = Color(spec.ink),
                    maxLines = 1
                )
                if (suffix.isNotEmpty()) {
                    Text(
                        text = suffix,
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium
                        ),
                        color = Color(spec.inkSub),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(bottom = 1.dp)
                    )
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION B — ◎ 本期画像  PERSONA BLUEPRINT CARD
// ─────────────────────────────────────────────────────────────────────────────

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PersonaBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec
) {
    val activeDots = remember(report) { computePersonaPearlActiveCount(report, 22) }

    GlacierBlueprintCard(
        chineseTitle = "本期画像",
        englishTag = "PERSONA",
        spec = spec
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.Bottom
            ) {
                Text(
                    text = report.persona.title,
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold
                    ),
                    color = Color(spec.ink),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "${report.uniqueTrackCount} 首 · ${report.uniqueArtistCount} 位创作者",
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 12.sp
                    ),
                    color = Color(spec.inkSub),
                    maxLines = 1
                )
            }

            PearlDotMatrixBar(
                totalDots = 22,
                activeDots = activeDots,
                activeColor = Color(spec.accent),
                inactiveColor = Color(spec.blueprintStroke).copy(alpha = 0.30f),
                dotDiameter = 6.dp
            )

            Text(
                text = report.persona.subtitle,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.sp),
                color = Color(spec.inkSub)
            )

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                report.persona.tags.forEach { tag ->
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .border(
                                0.8.dp,
                                Color(spec.blueprintStroke).copy(alpha = 0.45f),
                                RoundedCornerShape(50)
                            )
                            .padding(horizontal = 10.dp, vertical = 4.dp)
                    ) {
                        Text(
                            text = "# $tag",
                            style = MaterialTheme.typography.labelSmall.copy(
                                fontSize = 11.sp,
                                fontWeight = FontWeight.Medium
                            ),
                            color = Color(spec.inkSub),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION C — ◎ 一日节律 24H RHYTHM / ◎ 四季轨迹 / ◎ 曲库馆藏 COLLECTION
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun RhythmBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    val samples = remember(report.hourlyMinutes) { sampleClosedSpindleWave(report.hourlyMinutes, samples = 96) }
    val peaks = remember(samples) { findTopSeparatedPeaks(samples, maxPeaks = 3, minSeparation = 14) }
    val accent = Color(spec.accent)

    GlacierBlueprintCard(
        chineseTitle = "一日节律",
        englishTag = "24H RHYTHM",
        spec = spec
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            MirroredSpindleWaveform(
                samples = samples,
                peaks = peaks,
                accentColor = accent,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(104.dp)
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                listOf("00", "06", "12", "18", "24").forEach { tick ->
                    Text(
                        text = tick,
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 10.sp
                        ),
                        color = Color(spec.inkMuted)
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = report.peakHourLabel?.let { "高峰 · $it" } ?: "全天节律",
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium
                    ),
                    color = Color(spec.inkSub)
                )
                Text(
                    text = "累计 ${report.totalPlayCount} 次聆听",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp
                    ),
                    color = Color(spec.inkMuted)
                )
            }

            report.lateNightTrack?.let { late ->
                val isLatePlaying = currentTrackId == late.track.id && isPlaying
                HorizontalDivider(
                    thickness = 0.7.dp,
                    color = Color(spec.blueprintStroke).copy(alpha = 0.35f)
                )
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .clickable { onPlayTrack(late.track) }
                        .padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Text(
                        text = "☾ 深夜相伴 · 《${late.track.title}》 — ${late.track.artist}",
                        style = MaterialTheme.typography.bodyMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 12.sp
                        ),
                        color = Color(spec.ink),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    Spacer(Modifier.width(8.dp))
                    Icon(
                        imageVector = if (isLatePlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        contentDescription = if (isLatePlaying) "暂停深夜曲" else "播放深夜曲",
                        tint = accent,
                        modifier = Modifier.size(18.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun MonthlyArchiveBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec
) {
    val monthlySamples = remember(report.monthlyMinutes) {
        sampleClosedMonthlyWave(report.monthlyMinutes, samples = 72)
    }
    val peaks = remember(monthlySamples) { findTopSeparatedPeaks(monthlySamples, maxPeaks = 2, minSeparation = 14) }

    GlacierBlueprintCard(
        chineseTitle = "四季轨迹",
        englishTag = "12M ARCHIVE",
        spec = spec
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            MirroredSpindleWaveform(
                samples = monthlySamples,
                peaks = peaks,
                accentColor = Color(spec.accent),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(68.dp)
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                    listOf("01", "04", "07", "10", "12").forEach { m ->
                        Text(
                            text = "${m}月",
                            style = MaterialTheme.typography.labelSmall.copy(
                                fontFamily = FontFamily.Monospace,
                                fontSize = 10.sp
                            ),
                            color = Color(spec.inkMuted)
                        )
                    }
                }
                report.peakMonth?.let { pm ->
                    Text(
                        text = "峰值 ${pm}月",
                        style = MaterialTheme.typography.bodyMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 12.sp
                        ),
                        color = Color(spec.accent)
                    )
                }
            }
        }
    }
}

@Composable
private fun CollectionBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec
) {
    GlacierBlueprintCard(
        chineseTitle = "曲库馆藏",
        englishTag = "COLLECTION",
        spec = spec
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (report.platformShares.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    report.platformShares.take(4).forEach { share ->
                        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    text = share.label,
                                    style = MaterialTheme.typography.bodyMedium.copy(
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium
                                    ),
                                    color = Color(spec.ink)
                                )
                                Text(
                                    text = "${(share.ratio * 100).toInt()}% · ${share.count} 次",
                                    style = MaterialTheme.typography.labelSmall.copy(
                                        fontFamily = FontFamily.Monospace,
                                        fontSize = 11.sp
                                    ),
                                    color = Color(spec.inkSub)
                                )
                            }
                            PearlDotMatrixBar(
                                totalDots = 16,
                                activeDots = (share.ratio * 16f).toInt().coerceIn(1, 16),
                                activeColor = Color(spec.accent),
                                inactiveColor = Color(spec.blueprintStroke).copy(alpha = 0.28f),
                                dotDiameter = 5.dp
                            )
                        }
                    }
                }
                HorizontalDivider(
                    thickness = 0.7.dp,
                    color = Color(spec.blueprintStroke).copy(alpha = 0.35f)
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                CollectionSummaryItem("喜欢", "${report.favoritesCount}", spec, Modifier.weight(1f))
                CollectionSummaryItem("歌单", "${report.playlistsCount}", spec, Modifier.weight(1f))
                CollectionSummaryItem("收录", "${report.totalPlaylistTracksCount}", spec, Modifier.weight(1f))
                CollectionSummaryItem("离线", "${report.downloadsCount}", spec, Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun CollectionSummaryItem(
    label: String,
    value: String,
    spec: PosterPaletteSpec,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        Text(
            text = value,
            style = MaterialTheme.typography.titleLarge.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold
            ),
            color = Color(spec.ink)
        )
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall.copy(fontSize = 11.sp),
            color = Color(spec.inkMuted)
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION D — ◎ 相伴作品  SELECTED WORKS (Playable Vinyl-Peeking Track Rows)
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun SelectedWorksBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec,
    currentTrackId: String?,
    isPlaying: Boolean,
    onPlayTrack: (Track) -> Unit
) {
    val tracks = report.topTracks.take(5)

    GlacierBlueprintCard(
        chineseTitle = "相伴作品",
        englishTag = "SELECTED WORKS",
        spec = spec
    ) {
        Column {
            tracks.forEachIndexed { idx, stat ->
                if (idx > 0) {
                    HorizontalDivider(
                        thickness = 0.7.dp,
                        color = Color(spec.blueprintStroke).copy(alpha = 0.32f),
                        modifier = Modifier.padding(vertical = 10.dp)
                    )
                }
                SelectedWorkRow(
                    index = idx + 1,
                    stat = stat,
                    spec = spec,
                    isCurrent = currentTrackId == stat.track.id,
                    isPlaying = isPlaying,
                    onClick = { onPlayTrack(stat.track) }
                )
            }
        }
    }
}

@Composable
private fun SelectedWorkRow(
    index: Int,
    stat: RankedTrackStat,
    spec: PosterPaletteSpec,
    isCurrent: Boolean,
    isPlaying: Boolean,
    onClick: () -> Unit
) {
    val activeDots = computeTrackCompletionDots(stat.bestCompletionRatio, totalDots = 16)
    val trailingLabel = formatTrackCompletionLabel(stat)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        // Guaranteed 0-overlap 66.dp thumb (50.dp cover + 15.dp peeking vinyl) + 14.dp spacer
        MiniVinylCoverThumb(
            coverUrl = stat.track.coverUrl,
            coverSize = 50.dp,
            spec = spec
        )
        Spacer(Modifier.width(14.dp))

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp)
        ) {
            Text(
                text = String.format(Locale.US, "TRACK %02d", index),
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = 0.6.sp
                ),
                color = Color(spec.accent)
            )
            Text(
                text = stat.track.title,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold
                ),
                color = if (isCurrent) Color(spec.accent) else Color(spec.ink),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = stat.track.artist,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.sp),
                color = Color(spec.inkSub),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }

        Spacer(Modifier.width(10.dp))

        Column(
            horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.width(86.dp)
        ) {
            PearlDotMatrixBar(
                totalDots = 16,
                activeDots = activeDots,
                activeColor = Color(spec.accent),
                inactiveColor = Color(spec.blueprintStroke).copy(alpha = 0.28f),
                dotDiameter = 3.2.dp
            )
            if (isCurrent && isPlaying) {
                MiniEqualizerIndicator(isPlaying = true, color = Color(spec.accent))
            } else {
                Text(
                    text = trailingLabel,
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontFamily = FontFamily.Serif,
                        fontSize = 12.sp
                    ),
                    color = Color(spec.inkSub),
                    maxLines = 1
                )
            }
        }
    }
}

@Composable
private fun MiniVinylCoverThumb(
    coverUrl: String?,
    coverSize: Dp,
    spec: PosterPaletteSpec
) {
    val totalWidth = 66.dp
    Box(
        modifier = Modifier
            .width(totalWidth)
            .height(coverSize),
        contentAlignment = Alignment.CenterStart
    ) {
        // Dark-slate vinyl disc centered at x = 42.dp (46.dp diameter -> peeks 15.dp past 50.dp cover)
        Canvas(modifier = Modifier.fillMaxSize()) {
            if (size.width <= 0f || size.height <= 0f) return@Canvas
            val discRadius = 23.dp.toPx()
            val discCenter = Offset(x = 42.dp.toPx(), y = size.height / 2f)
            drawCircle(
                color = Color(spec.vinylDisc),
                radius = discRadius,
                center = discCenter
            )
            val groove = Color(spec.accent).copy(alpha = 0.34f)
            drawCircle(
                color = groove,
                radius = discRadius * 0.78f,
                center = discCenter,
                style = Stroke(width = 0.8.dp.toPx())
            )
            drawCircle(
                color = groove,
                radius = discRadius * 0.54f,
                center = discCenter,
                style = Stroke(width = 0.8.dp.toPx())
            )
            drawCircle(
                color = Color(spec.accent),
                radius = 5.5.dp.toPx(),
                center = discCenter
            )
            drawCircle(
                color = Color(spec.bg),
                radius = 2.dp.toPx(),
                center = discCenter
            )
        }

        // Square album cover sitting cleanly at x = 0..50.dp in front of vinyl
        Box(
            modifier = Modifier
                .size(coverSize)
                .clip(RoundedCornerShape(8.dp))
                .border(0.8.dp, Color(spec.blueprintStroke).copy(alpha = 0.65f), RoundedCornerShape(8.dp))
        ) {
            if (!coverUrl.isNullOrBlank()) {
                AlbumArtwork(
                    url = coverUrl,
                    contentDescription = null,
                    size = coverSize,
                    cornerRadius = 8.dp
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(spec.heroCard)),
                    contentAlignment = Alignment.Center
                ) {
                    ConcentricRingDot(color = Color(spec.accent), size = 18.dp)
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION E — ◎ 偏爱创作者  FAVORITE ARTISTS
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun FavoriteArtistsBlueprintCard(
    report: ListeningReport,
    spec: PosterPaletteSpec
) {
    val lead = report.topArtists.firstOrNull() ?: return
    val others = report.topArtists.drop(1).take(4)
    val maxListened = lead.listenedMs.coerceAtLeast(1L)

    GlacierBlueprintCard(
        chineseTitle = "偏爱创作者",
        englishTag = "FAVORITE ARTISTS",
        spec = spec
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(58.dp)
                        .clip(CircleShape)
                        .border(1.2.dp, Color(spec.accent).copy(alpha = 0.72f), CircleShape)
                        .padding(2.dp)
                ) {
                    AlbumArtwork(
                        url = lead.coverUrl,
                        contentDescription = lead.name,
                        size = 54.dp,
                        cornerRadius = 27.dp
                    )
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    Text(
                        text = lead.name,
                        style = MaterialTheme.typography.titleLarge.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = Color(spec.ink),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "${lead.distinctTracks} 首作品 · 播放 ${lead.playCount} 次",
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.sp),
                        color = Color(spec.inkSub)
                    )
                    if (lead.topTrackTitle.isNotBlank()) {
                        Text(
                            text = "常听《${lead.topTrackTitle}》",
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 12.sp
                            ),
                            color = Color(spec.accent),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }

            if (others.isNotEmpty()) {
                HorizontalDivider(
                    thickness = 0.7.dp,
                    color = Color(spec.blueprintStroke).copy(alpha = 0.32f)
                )
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    others.forEachIndexed { idx, artist ->
                        ArtistPearlRow(
                            rank = idx + 2,
                            artist = artist,
                            ratio = (artist.listenedMs.toFloat() / maxListened.toFloat()).coerceIn(0.14f, 1f),
                            spec = spec
                        )
                    }
                }
            }

            Text(
                text = "共与 ${report.uniqueArtistCount} 位创作者相遇",
                style = MaterialTheme.typography.bodyMedium.copy(
                    fontFamily = FontFamily.Serif,
                    fontSize = 12.sp
                ),
                color = Color(spec.inkMuted)
            )
        }
    }
}

@Composable
private fun ArtistPearlRow(
    rank: Int,
    artist: RankedArtistStat,
    ratio: Float,
    spec: PosterPaletteSpec
) {
    val activeDots = (ratio * 14f).toInt().coerceIn(2, 14)
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = String.format(Locale.US, "%02d", rank),
            style = MaterialTheme.typography.labelMedium.copy(
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium
            ),
            color = Color(spec.inkMuted),
            modifier = Modifier.width(26.dp)
        )
        Text(
            text = artist.name,
            style = MaterialTheme.typography.bodyLarge.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold
            ),
            color = Color(spec.ink),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        Spacer(Modifier.width(10.dp))
        Column(
            horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.width(96.dp)
        ) {
            PearlDotMatrixBar(
                totalDots = 14,
                activeDots = activeDots,
                activeColor = Color(spec.accent),
                inactiveColor = Color(spec.blueprintStroke).copy(alpha = 0.28f),
                dotDiameter = 3.2.dp
            )
            Text(
                text = "${artist.playCount} 次",
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                    fontSize = 10.sp
                ),
                color = Color(spec.inkSub)
            )
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION F — POETIC CLOSING LINE + 3-EDITION SWITCHER + EXPORT BAR
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun JournalClosingAndExportSection(
    report: ListeningReport,
    selectedTheme: ReportPosterTheme,
    spec: PosterPaletteSpec,
    isExportingPoster: Boolean,
    onSelectTheme: (ReportPosterTheme) -> Unit,
    onSavePoster: () -> Unit,
    onSharePoster: () -> Unit
) {
    val ink = Color(spec.ink)
    val stroke = Color(spec.blueprintStroke)
    val accent = Color(spec.accent)

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Text(
            text = poeticClosingLineFor(report),
            style = MaterialTheme.typography.titleMedium.copy(
                fontFamily = FontFamily.Serif,
                fontSize = 16.sp,
                lineHeight = 25.sp,
                fontWeight = FontWeight.Normal
            ),
            color = ink.copy(alpha = 0.88f),
            modifier = Modifier.padding(horizontal = 2.dp)
        )

        // Understated 3-Edition Blueprint Hairline Selector
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            ReportPosterTheme.entries.forEach { theme ->
                val selected = theme == selectedTheme
                val themeSpec = posterPaletteFor(theme)
                Surface(
                    onClick = { onSelectTheme(theme) },
                    shape = RoundedCornerShape(12.dp),
                    color = if (selected) Color(spec.floatPillBg) else Color(spec.cardBg).copy(alpha = 0.55f),
                    border = BorderStroke(
                        width = if (selected) 1.1.dp else 0.8.dp,
                        color = if (selected) accent else stroke.copy(alpha = 0.36f)
                    ),
                    modifier = Modifier.weight(1f)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 9.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(
                            modifier = Modifier
                                .size(11.dp)
                                .clip(CircleShape)
                                .background(Color(themeSpec.bg))
                                .border(1.5.dp, Color(themeSpec.accent), CircleShape)
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = theme.label,
                            style = MaterialTheme.typography.labelMedium.copy(
                                fontFamily = FontFamily.Serif,
                                fontSize = 12.sp,
                                fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal
                            ),
                            color = if (selected) ink else Color(spec.inkSub),
                            maxLines = 1
                        )
                    }
                }
            }
        }

        // Understated Glacier-Slate Export & Share Actions
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Surface(
                onClick = { if (!isExportingPoster) onSavePoster() },
                shape = RoundedCornerShape(14.dp),
                color = Color(spec.heroCard),
                border = BorderStroke(0.9.dp, accent.copy(alpha = 0.75f)),
                modifier = Modifier.weight(1.35f)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 13.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isExportingPoster) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = Color(spec.heroText)
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.Download,
                            contentDescription = null,
                            tint = Color(spec.heroText),
                            modifier = Modifier.size(17.dp)
                        )
                    }
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = if (isExportingPoster) "正在生成…" else "保存报告长图",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontWeight = FontWeight.Bold
                        ),
                        color = Color(spec.heroText),
                        maxLines = 1
                    )
                }
            }

            Surface(
                onClick = { if (!isExportingPoster) onSharePoster() },
                shape = RoundedCornerShape(14.dp),
                color = Color(spec.cardBg),
                border = BorderStroke(0.9.dp, stroke),
                modifier = Modifier.weight(1f)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 13.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Share,
                        contentDescription = null,
                        tint = ink,
                        modifier = Modifier.size(16.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = "分享报告",
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontWeight = FontWeight.Bold
                        ),
                        color = ink,
                        maxLines = 1
                    )
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// REUSABLE BLUEPRINT CARD, ACOUSTIC HORIZON, SPINDLE WAVE & PEARL MATRIX
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun GlacierBlueprintCard(
    chineseTitle: String,
    englishTag: String,
    spec: PosterPaletteSpec,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = Color(spec.cardBg),
        border = BorderStroke(0.9.dp, Color(spec.blueprintStroke)),
        modifier = modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp)
                ) {
                    ConcentricRingDot(color = Color(spec.accent), size = 10.dp)
                    Text(
                        text = chineseTitle,
                        style = MaterialTheme.typography.titleMedium.copy(
                            fontFamily = FontFamily.Serif,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        color = Color(spec.ink)
                    )
                    Text(
                        text = englishTag,
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            letterSpacing = 0.7.sp
                        ),
                        color = Color(spec.inkSub)
                    )
                }

                // Subtle acoustic wave-notch horizon line
                AcousticNotchHorizonLine(
                    color = Color(spec.blueprintStroke).copy(alpha = 0.52f),
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(6.dp)
                )
            }

            content()
        }
    }
}

@Composable
private fun ConcentricRingDot(
    color: Color,
    size: Dp
) {
    Canvas(modifier = Modifier.size(size)) {
        if (this.size.width <= 0f || this.size.height <= 0f) return@Canvas
        val r = (this.size.minDimension / 2f).coerceAtLeast(1f)
        drawCircle(
            color = color,
            radius = (r - 0.6.dp.toPx()).coerceAtLeast(0.5f),
            style = Stroke(width = 1.dp.toPx())
        )
        drawCircle(
            color = color,
            radius = (r * 0.42f).coerceAtLeast(0.5f)
        )
    }
}

@Composable
private fun AcousticNotchHorizonLine(
    color: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        if (size.width <= 0f || size.height <= 0f) return@Canvas
        val w = size.width
        val baseY = size.height - 1.dp.toPx()
        val notchFractions = floatArrayOf(0.22f, 0.43f, 0.68f, 0.85f)
        val notchHalfW = 7.dp.toPx()
        val notchDip = 2.5.dp.toPx()
        val path = Path()
        val steps = 96
        for (i in 0..steps) {
            val t = i / steps.toFloat()
            val x = w * t
            var dy = 0f
            for (nf in notchFractions) {
                val dist = abs(x - w * nf)
                if (dist < notchHalfW) {
                    val u = dist / notchHalfW
                    dy = -notchDip * (0.5f * (1f + cos(u * PI).toFloat()))
                    break
                }
            }
            if (i == 0) path.moveTo(x, baseY + dy) else path.lineTo(x, baseY + dy)
        }
        drawPath(
            path = path,
            color = color,
            style = Stroke(width = 0.9.dp.toPx())
        )
    }
}

@Composable
private fun PearlDotMatrixBar(
    totalDots: Int,
    activeDots: Int,
    activeColor: Color,
    inactiveColor: Color,
    dotDiameter: Dp,
    modifier: Modifier = Modifier
) {
    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(dotDiameter + 1.dp)
    ) {
        if (size.width <= 0f || size.height <= 0f || totalDots <= 0) return@Canvas
        val r = dotDiameter.toPx() / 2f
        val span = (size.width - r * 2f).coerceAtLeast(1f)
        val step = if (totalDots > 1) span / (totalDots - 1).toFloat() else 0f
        val cy = size.height / 2f
        for (i in 0 until totalDots) {
            drawCircle(
                color = if (i < activeDots) activeColor else inactiveColor,
                radius = r,
                center = Offset(r + step * i, cy)
            )
        }
    }
}

@Composable
private fun MirroredSpindleWaveform(
    samples: FloatArray,
    peaks: List<Int>,
    accentColor: Color,
    modifier: Modifier = Modifier
) {
    var waveAppeared by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { waveAppeared = true }
    val reveal by animateFloatAsState(
        targetValue = if (waveAppeared) 1f else 0f,
        animationSpec = tween(durationMillis = 680, easing = FastOutSlowInEasing),
        label = "spindleWaveReveal"
    )
    Canvas(modifier = modifier) {
        if (size.width <= 0f || size.height <= 0f || samples.size < 3) return@Canvas
        val w = size.width
        val midY = size.height / 2f
        val halfH = (size.height / 2f - 4.dp.toPx()).coerceAtLeast(8f)
        val denom = (samples.size - 1).toFloat()

        val poly = Path()
        val upper = Path()
        val lower = Path()

        for (i in samples.indices) {
            val x = w * (i / denom)
            val amp = samples[i] * halfH * reveal
            val uy = midY - amp
            val ly = midY + amp
            if (i == 0) {
                poly.moveTo(x, midY)
                upper.moveTo(x, uy)
                lower.moveTo(x, ly)
            } else {
                poly.lineTo(x, uy)
                upper.lineTo(x, uy)
                lower.lineTo(x, ly)
            }
        }
        for (i in samples.indices.reversed()) {
            val x = w * (i / denom)
            val amp = samples[i] * halfH * reveal
            poly.lineTo(x, midY + amp)
        }
        poly.close()

        drawPath(path = poly, color = accentColor.copy(alpha = 0.22f))
        drawLine(
            color = accentColor.copy(alpha = 0.75f),
            start = Offset(0f, midY),
            end = Offset(w, midY),
            strokeWidth = 1.dp.toPx()
        )
        val strokeStyle = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
        drawPath(path = upper, color = accentColor, style = strokeStyle)
        drawPath(path = lower, color = accentColor, style = strokeStyle)

        peaks.forEach { idx ->
            val px = w * (idx / denom)
            val amp = samples[idx] * halfH * reveal
            val r = (amp * 0.24f).coerceIn(3.dp.toPx(), 7.5.dp.toPx())
            drawCircle(
                color = accentColor,
                radius = r,
                center = Offset(px, midY),
                style = Stroke(width = 1.dp.toPx())
            )
            drawCircle(
                color = accentColor,
                radius = r * 0.42f,
                center = Offset(px, midY)
            )
        }
    }
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawJournalRipples(
    rippleColor: Color,
    centers: List<Offset>
) {
    val radiiDp = listOf(10.dp, 18.dp, 28.dp, 40.dp)
    val offsetsDp = listOf(
        0.dp to 0.dp,
        (-44).dp to (-22).dp,
        42.dp to (-30).dp,
        (-30).dp to 36.dp,
        38.dp to 28.dp
    )
    centers.forEachIndexed { cIdx, base ->
        offsetsDp.forEachIndexed { oIdx, (dx, dy) ->
            val cx = base.x + dx.toPx()
            val cy = base.y + dy.toPx()
            val r = radiiDp[(cIdx + oIdx) % radiiDp.size].toPx()
            val alpha = 0.08f + ((cIdx + oIdx) % 3) * 0.055f
            drawCircle(
                color = rippleColor.copy(alpha = alpha),
                radius = r,
                center = Offset(cx, cy),
                style = Stroke(width = 1.dp.toPx())
            )
            if (oIdx % 2 == 0) {
                drawCircle(
                    color = rippleColor.copy(alpha = (alpha + 0.04f).coerceAtMost(0.24f)),
                    radius = r * 0.52f,
                    center = Offset(cx, cy),
                    style = Stroke(width = 0.9.dp.toPx())
                )
            }
        }
    }
}

private fun sampleClosedMonthlyWave(monthlyMinutes: List<Int>, samples: Int = 72): FloatArray {
    val safeMonths = if (monthlyMinutes.size == 12) {
        monthlyMinutes
    } else {
        List(12) { monthlyMinutes.getOrElse(it) { 0 } }
    }
    val maxVal = (safeMonths.maxOrNull() ?: 1).coerceAtLeast(1).toFloat()
    val anchorX = FloatArray(14)
    val anchorY = FloatArray(14)
    anchorX[0] = 0f
    anchorY[0] = 0f
    for (m in 0 until 12) {
        anchorX[m + 1] = (m + 0.5f) / 12f
        val norm = safeMonths[m] / maxVal
        anchorY[m + 1] = if (norm > 0f) (0.16f + 0.84f * norm) else 0.06f
    }
    anchorX[13] = 1f
    anchorY[13] = 0f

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

// ─────────────────────────────────────────────────────────────────────────────
// EMPTY & ERROR FALLBACK STATES
// ─────────────────────────────────────────────────────────────────────────────

@Composable
private fun JournalEmptyState(
    period: ListeningReportPeriod,
    chrome: ReportEditionChrome,
    onJumpToYear: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .clip(CircleShape)
                .background(chrome.iconButtonBg)
                .border(0.9.dp, chrome.iconButtonBorder, CircleShape),
            contentAlignment = Alignment.Center
        ) {
            ConcentricRingDot(color = chrome.accent, size = 30.dp)
        }
        Spacer(Modifier.height(20.dp))
        Text(
            text = when (period) {
                ListeningReportPeriod.TODAY -> "今日暂无聆听记录"
                ListeningReportPeriod.MONTH -> "本月暂无聆听记录"
                ListeningReportPeriod.YEAR -> "还没有留下旋律足迹"
            },
            style = MaterialTheme.typography.titleLarge.copy(
                fontFamily = FontFamily.Serif,
                fontWeight = FontWeight.Bold
            ),
            color = chrome.ink,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "播放一首喜欢的歌曲，轻雪将为你落笔成册",
            style = MaterialTheme.typography.bodyMedium,
            color = chrome.inkSub,
            textAlign = TextAlign.Center
        )
        if (period != ListeningReportPeriod.YEAR) {
            Spacer(Modifier.height(22.dp))
            Surface(
                onClick = onJumpToYear,
                shape = RoundedCornerShape(14.dp),
                color = chrome.ctaBg,
                border = BorderStroke(0.9.dp, chrome.accent.copy(alpha = 0.65f))
            ) {
                Text(
                    text = "查看年度典藏",
                    style = MaterialTheme.typography.titleMedium.copy(
                        fontFamily = FontFamily.Serif,
                        fontWeight = FontWeight.Bold
                    ),
                    color = chrome.ctaText,
                    modifier = Modifier.padding(horizontal = 22.dp, vertical = 11.dp)
                )
            }
        }
    }
}

@Composable
private fun JournalLoadErrorState(
    chrome: ReportEditionChrome,
    onRetry: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        ConcentricRingDot(color = chrome.accent, size = 34.dp)
        Spacer(Modifier.height(16.dp))
        Text(
            text = "聆听手账暂时未能加载",
            style = MaterialTheme.typography.titleLarge.copy(
                fontFamily = FontFamily.Serif,
                fontWeight = FontWeight.Bold
            ),
            color = chrome.ink,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "轻触下方按钮重新整理",
            style = MaterialTheme.typography.bodyMedium,
            color = chrome.inkSub,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(22.dp))
        Surface(
            onClick = onRetry,
            shape = RoundedCornerShape(14.dp),
            color = chrome.ctaBg,
            border = BorderStroke(0.9.dp, chrome.accent.copy(alpha = 0.65f))
        ) {
            Text(
                text = "重新加载",
                style = MaterialTheme.typography.titleMedium.copy(
                    fontFamily = FontFamily.Serif,
                    fontWeight = FontWeight.Bold
                ),
                color = chrome.ctaText,
                modifier = Modifier.padding(horizontal = 24.dp, vertical = 11.dp)
            )
        }
    }
}
