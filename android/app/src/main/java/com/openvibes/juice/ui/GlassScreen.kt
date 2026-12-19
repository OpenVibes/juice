package com.openvibes.juice.ui

import android.graphics.Paint
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.data.Api
import com.openvibes.juice.data.CupMode
import com.openvibes.juice.data.Glass
import com.openvibes.juice.data.GlassDetail
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.HistoryResponse
import com.openvibes.juice.data.JuiceFmt
import com.openvibes.juice.data.RgbColor
import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GlassScreen(
    api: Api,
    glassId: String,
    emptyText: String,
    initialGlass: Glass?,
    onBack: () -> Unit,
    onGlassChanged: () -> Unit,
    onShowSnack: (String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var detail by remember(glassId) { mutableStateOf<GlassDetail?>(null) }
    var history by remember(glassId) { mutableStateOf<HistoryResponse?>(null) }
    var hours by remember(glassId) { mutableIntStateOf(24) }
    var loading by remember(glassId) { mutableStateOf(true) }
    var historyLoading by remember(glassId) { mutableStateOf(false) }
    var error by remember(glassId) { mutableStateOf<String?>(null) }
    var showRename by remember { mutableStateOf(false) }
    var busyPatch by remember { mutableStateOf(false) }

    var animTime by remember { mutableDoubleStateOf(3.3) }
    LaunchedEffect(Unit) {
        val start = System.nanoTime()
        while (true) {
            animTime = 3.3 + (System.nanoTime() - start) / 1_000_000_000.0
            delay(80L)
        }
    }

    suspend fun loadDetail() {
        loading = detail == null
        error = null
        try {
            detail = api.glass(glassId)
        } catch (e: Exception) {
            error = e.message ?: "Couldn't load glass."
        } finally {
            loading = false
        }
    }

    suspend fun loadHistory(h: Int) {
        historyLoading = true
        try {
            history = api.history(glassId, h)
        } catch (_: Exception) {
            history = null
        } finally {
            historyLoading = false
        }
    }

    LaunchedEffect(glassId) {
        loadDetail()
    }
    LaunchedEffect(glassId, hours) {
        loadHistory(hours)
    }

    val glass = detail?.glass ?: initialGlass
    val computer = detail?.computer

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(JuiceColors.Ground),
    ) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = JuiceColors.Ground,
                titleContentColor = JuiceColors.Text,
            ),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.Outlined.ArrowBack, contentDescription = "Back", tint = JuiceColors.Text)
                }
            },
            title = {
                Column {
                    Text(
                        text = glass?.displayName ?: "Glass",
                        fontSize = 18.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = JuiceColors.Text,
                    )
                    if (computer != null) {
                        Text(
                            text = computer.name,
                            fontSize = 12.sp,
                            color = JuiceColors.TextSecondary,
                        )
                    }
                }
            },
            actions = {
                if (glass != null) {
                    IconButton(onClick = { showRename = true }) {
                        Icon(Icons.Outlined.Edit, contentDescription = "Rename", tint = JuiceColors.TextSecondary)
                    }
                }
                IconButton(
                    onClick = {
                        scope.launch {
                            runCatching { api.refresh(computer?.id) }
                                .onSuccess { onShowSnack("Refresh requested") }
                                .onFailure { onShowSnack(it.message ?: "Refresh failed") }
                            delay(800L)
                            loadDetail()
                            loadHistory(hours)
                        }
                    },
                ) {
                    Icon(Icons.Outlined.Refresh, contentDescription = "Refresh", tint = JuiceColors.TextSecondary)
                }
            },
        )

        if (glass == null && loading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = JuiceColors.Grapefruit, strokeWidth = 2.5.dp)
            }
            return@Column
        }

        if (glass == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(error ?: "Glass not found", color = JuiceColors.TextSecondary, fontSize = 14.sp)
            }
            return@Column
        }

        val c1 = RgbColor.fromHex(glass.primaryHex)
        val c2 = glass.secondaryHex?.let { RgbColor.fromHex(it) }
        val accent = Color(c1.toArgbInt())
        val now = Instant.now()
        val targetLevel = when (glass.state) {
            GlassState.MISSING, GlassState.EMPTY, GlassState.ERROR -> 0f
            else -> ((glass.percentLeft ?: 0.0) / 100.0).toFloat().coerceIn(0f, 1f)
        }
        val level by animateFloatAsState(
            targetValue = targetLevel,
            animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessLow),
            label = "detailGlassLevel",
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = 28.dp),
        ) {
            // Hero glass on counter bar
            item(key = "hero") {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(
                            Brush.verticalGradient(
                                listOf(JuiceColors.Ground, Color(0xFF21131A), JuiceColors.Ground),
                            )
                        ),
                ) {
                    GlassCanvas(
                        glass = glass,
                        level = level,
                        c1 = c1,
                        c2 = c2,
                        emptyText = emptyText,
                        time = animTime,
                        selected = false,
                        reflectionFraction = 0.20f,
                        drawBarLine = true,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(250.dp),
                    )
                }
            }

            // Big percentage & meta
            item(key = "summary") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Row(verticalAlignment = Alignment.Bottom) {
                        Text(
                            text = JuiceFmt.percentText(glass.percentLeft),
                            fontSize = 44.sp,
                            fontWeight = FontWeight.Bold,
                            color = if (glass.isEmpty) JuiceColors.TextMuted else JuiceColors.Text,
                        )
                        if (glass.percentLeft != null && !glass.isError && !glass.isMissing) {
                            Text(
                                text = "% left",
                                fontSize = 18.sp,
                                fontWeight = FontWeight.Medium,
                                color = JuiceColors.TextSecondary,
                                modifier = Modifier.padding(start = 4.dp, bottom = 7.dp),
                            )
                        }
                    }
                    val subParts = buildList {
                        glass.cupWindowTitle?.let { add(it) }
                        val cd = JuiceFmt.countdown(glass.resetsAt, now)
                        if (cd != null) {
                            val clk = JuiceFmt.resetClock(glass.resetsAt, now)
                            add(if (cd == "now") "refills now" else "refills in $cd" + (clk?.let { " ($it)" } ?: ""))
                        } else if (glass.isMissing) {
                            add("not installed")
                        }
                    }
                    if (subParts.isNotEmpty()) {
                        Text(
                            text = subParts.joinToString(" · "),
                            color = if (glass.isStale) JuiceColors.Amber else JuiceColors.TextSecondary,
                            fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace,
                        )
                    }
                    if (!glass.account.isNullOrBlank() || !glass.plan.isNullOrBlank()) {
                        Spacer(Modifier.height(8.dp))
                        val pill = listOfNotNull(glass.account, glass.plan).filter { it.isNotBlank() }.joinToString(" · ")
                        Text(
                            text = pill,
                            color = JuiceColors.TextSecondary,
                            fontSize = 11.sp,
                            fontFamily = FontFamily.Monospace,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(JuiceColors.PillBg)
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                        )
                    }
                }
            }

            // Error banner if present
            if (!glass.error.isNullOrBlank()) {
                item(key = "error") {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 14.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(JuiceColors.Surface)
                            .border(1.dp, JuiceColors.Amber.copy(alpha = 0.45f), RoundedCornerShape(12.dp))
                            .padding(14.dp),
                    ) {
                        Column {
                            Text(
                                text = if (glass.isStale) "Latest read failed (showing older data)" else "Couldn't read limits",
                                color = JuiceColors.Amber,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Spacer(Modifier.height(4.dp))
                            Text(glass.error, color = JuiceColors.Text, fontSize = 13.sp)
                        }
                    }
                }
            }

            // Windows section
            if (glass.windows.isNotEmpty()) {
                item(key = "windows") {
                    SectionCard(title = "Windows", modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                        glass.windows.forEachIndexed { i, w ->
                            val pct = w.percentLeft.coerceIn(0.0, 100.0)
                            val isCup = w.id == glass.cupWindow
                            Column(Modifier.fillMaxWidth()) {
                                Row(
                                    Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text(
                                            text = w.title,
                                            color = JuiceColors.Text,
                                            fontSize = 14.sp,
                                            fontWeight = if (isCup) FontWeight.SemiBold else FontWeight.Normal,
                                        )
                                        if (isCup) {
                                            Spacer(Modifier.width(6.dp))
                                            Text(
                                                text = "CUP",
                                                color = accent,
                                                fontSize = 9.sp,
                                                fontWeight = FontWeight.Bold,
                                                fontFamily = FontFamily.Monospace,
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(4.dp))
                                                    .background(accent.copy(alpha = 0.16f))
                                                    .padding(horizontal = 5.dp, vertical = 1.dp),
                                            )
                                        }
                                    }
                                    Text(
                                        text = "${JuiceFmt.percentText(pct)}%",
                                        color = JuiceColors.Text,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Bold,
                                        fontFamily = FontFamily.Monospace,
                                    )
                                }
                                Spacer(Modifier.height(6.dp))
                                Box(
                                    Modifier
                                        .fillMaxWidth()
                                        .height(8.dp)
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(JuiceColors.SurfaceHigh),
                                ) {
                                    Box(
                                        Modifier
                                            .fillMaxWidth((pct / 100.0).toFloat())
                                            .height(8.dp)
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(accent),
                                    )
                                }
                                val cd = JuiceFmt.countdown(w.resetsAt, now)
                                val clk = JuiceFmt.resetClock(w.resetsAt, now)
                                if (cd != null) {
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        text = listOfNotNull(
                                            clk?.let { "refills at $it" },
                                            if (cd == "now") "now" else "in $cd",
                                        ).joinToString(" · "),
                                        color = JuiceColors.TextSecondary,
                                        fontSize = 11.sp,
                                        fontFamily = FontFamily.Monospace,
                                    )
                                }
                            }
                            if (i < glass.windows.lastIndex) {
                                Spacer(Modifier.height(14.dp))
                            }
                        }
                    }
                }
            }

            // History chart
            item(key = "history") {
                SectionCard(
                    title = "History",
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                    trailing = {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            listOf(24 to "24h", 168 to "7d", 720 to "30d").forEach { (h, label) ->
                                val sel = hours == h
                                Text(
                                    text = label,
                                    fontSize = 11.sp,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal,
                                    color = if (sel) Color(0xFF1A080D) else JuiceColors.TextSecondary,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(if (sel) JuiceColors.Grapefruit else JuiceColors.SurfaceHigh)
                                        .clickable { hours = h }
                                        .padding(horizontal = 9.dp, vertical = 4.dp),
                                )
                            }
                        }
                    },
                ) {
                    val hist = history
                    when {
                        historyLoading && hist == null -> {
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .height(140.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = accent, strokeWidth = 2.dp, modifier = Modifier.size(22.dp))
                            }
                        }
                        hist == null || hist.windows.all { it.points.isEmpty() } -> {
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .height(90.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text("No history points yet", color = JuiceColors.TextMuted, fontSize = 12.sp)
                            }
                        }
                        else -> {
                            HistoryChart(
                                history = hist,
                                primaryColor = accent,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(160.dp),
                            )
                        }
                    }
                }
            }

            // Cup choice & Hide toggle
            item(key = "controls") {
                SectionCard(title = "Glass options", modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                    Text("Cup shows", color = JuiceColors.TextSecondary, fontSize = 12.sp)
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        CupMode.entries.forEach { mode ->
                            val selected = glass.cup == mode
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (selected) JuiceColors.Grapefruit else JuiceColors.SurfaceHigh)
                                    .clickable(enabled = !busyPatch) {
                                        busyPatch = true
                                        scope.launch {
                                            try {
                                                val updated = api.patchGlass(glass.id, cup = mode)
                                                detail = detail?.copy(glass = updated)
                                                onGlassChanged()
                                            } catch (e: Exception) {
                                                onShowSnack(e.message ?: "Couldn't update cup")
                                            } finally {
                                                busyPatch = false
                                            }
                                        }
                                    }
                                    .padding(vertical = 10.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = mode.label,
                                    fontSize = 13.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                    color = if (selected) Color(0xFF1A080D) else JuiceColors.Text,
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(16.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            if (glass.hidden) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                            contentDescription = null,
                            tint = JuiceColors.TextSecondary,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Hidden from shelf", color = JuiceColors.Text, fontSize = 14.sp)
                            Text("Still tracked in the feed", color = JuiceColors.TextMuted, fontSize = 11.sp)
                        }
                        Switch(
                            checked = glass.hidden,
                            enabled = !busyPatch,
                            onCheckedChange = { hide ->
                                busyPatch = true
                                scope.launch {
                                    try {
                                        val updated = api.patchGlass(glass.id, hidden = hide)
                                        detail = detail?.copy(glass = updated)
                                        onGlassChanged()
                                    } catch (e: Exception) {
                                        onShowSnack(e.message ?: "Couldn't update visibility")
                                    } finally {
                                        busyPatch = false
                                    }
                                }
                            },
                            colors = SwitchDefaults.colors(
                                checkedThumbColor = Color(0xFF1A080D),
                                checkedTrackColor = JuiceColors.Grapefruit,
                                uncheckedThumbColor = JuiceColors.TextSecondary,
                                uncheckedTrackColor = JuiceColors.SurfaceHigh,
                            ),
                        )
                    }
                }
            }

            // Source footer
            item(key = "source") {
                val readAgo = JuiceFmt.ago(glass.fetchedAt, now)
                val bits = buildList {
                    if (glass.source.isNotBlank()) add("from ${glass.source}")
                    if (readAgo != null) add("read $readAgo")
                    if (glass.fromLastSession) add("last session")
                }
                if (bits.isNotEmpty()) {
                    Text(
                        text = bits.joinToString(" · "),
                        color = JuiceColors.TextMuted,
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                    )
                }
            }
        }
    }

    if (showRename && glass != null) {
        var text by remember(glass.customName, glass.name) { mutableStateOf(glass.customName.orEmpty()) }
        AlertDialog(
            onDismissRequest = { showRename = false },
            containerColor = JuiceColors.Surface,
            title = { Text("Rename glass", color = JuiceColors.Text) },
            text = {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    label = { Text("Custom name") },
                    placeholder = { Text(glass.name, color = JuiceColors.TextMuted) },
                    singleLine = true,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = JuiceColors.Grapefruit,
                        unfocusedBorderColor = JuiceColors.Hairline,
                        focusedTextColor = JuiceColors.Text,
                        unfocusedTextColor = JuiceColors.Text,
                    ),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showRename = false
                        val trimmed = text.trim()
                        scope.launch {
                            try {
                                val updated = if (trimmed.isEmpty()) {
                                    api.patchGlass(glass.id, resetCustomName = true)
                                } else {
                                    api.patchGlass(glass.id, customName = trimmed)
                                }
                                detail = detail?.copy(glass = updated)
                                onGlassChanged()
                            } catch (e: Exception) {
                                onShowSnack(e.message ?: "Rename failed")
                            }
                        }
                    },
                ) {
                    Text("Save", color = JuiceColors.Grapefruit)
                }
            },
            dismissButton = {
                TextButton(onClick = { showRename = false }) {
                    Text("Cancel", color = JuiceColors.TextSecondary)
                }
            },
        )
    }
}

@Composable
private fun SectionCard(
    title: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(JuiceColors.Surface)
            .border(1.dp, JuiceColors.Hairline, RoundedCornerShape(16.dp))
            .padding(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = title,
                color = JuiceColors.TextSecondary,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
            )
            trailing?.invoke()
        }
        Spacer(Modifier.height(12.dp))
        content()
    }
}

@Composable
private fun HistoryChart(
    history: HistoryResponse,
    primaryColor: Color,
    modifier: Modifier = Modifier,
) {
    val palette = remember(primaryColor) {
        listOf(primaryColor, JuiceColors.Mint, JuiceColors.Amber, Color(0xFF9F8CFF))
    }
    Column(modifier = modifier) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
        ) {
            val leftPad = 32f
            val rightPad = 8f
            val topPad = 8f
            val bottomPad = 14f
            val chartW = (size.width - leftPad - rightPad).coerceAtLeast(10f)
            val chartH = (size.height - topPad - bottomPad).coerceAtLeast(10f)

            val allTs = history.windows.flatMap { w ->
                w.points.mapNotNull { JuiceFmt.parseIso(it.at)?.toEpochMilli() }
            }
            if (allTs.isEmpty()) return@Canvas
            val minT = allTs.minOrNull()!!
            val maxT = allTs.maxOrNull()!!.coerceAtLeast(minT + 1L)

            val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = android.graphics.Color.parseColor("#6E6266")
                textSize = 24f
                textAlign = Paint.Align.RIGHT
            }
            val dash = PathEffect.dashPathEffect(floatArrayOf(6f, 6f))
            for (pct in listOf(0, 50, 100)) {
                val y = topPad + chartH * (1f - pct / 100f)
                drawLine(
                    JuiceColors.Hairline,
                    Offset(leftPad, y),
                    Offset(leftPad + chartW, y),
                    strokeWidth = 1f,
                    pathEffect = if (pct == 50) dash else null,
                )
                drawIntoCanvas { canvas ->
                    canvas.nativeCanvas.drawText("$pct", leftPad - 6f, y + 8f, labelPaint)
                }
            }

            history.windows.forEachIndexed { idx, w ->
                val pts = w.points.mapNotNull { p ->
                    val ts = JuiceFmt.parseIso(p.at)?.toEpochMilli() ?: return@mapNotNull null
                    ts to p.percentLeft.coerceIn(0.0, 100.0).toFloat()
                }.sortedBy { it.first }
                if (pts.isEmpty()) return@forEachIndexed
                val col = palette[idx % palette.size]
                val path = Path()
                pts.forEachIndexed { pi, (ts, pct) ->
                    val x = leftPad + ((ts - minT).toFloat() / (maxT - minT).toFloat()) * chartW
                    val y = topPad + chartH * (1f - pct / 100f)
                    if (pi == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                if (pts.size == 1) {
                    val (ts, pct) = pts[0]
                    val x = leftPad + ((ts - minT).toFloat() / (maxT - minT).toFloat()) * chartW
                    val y = topPad + chartH * (1f - pct / 100f)
                    drawCircle(col, 4f, Offset(x, y))
                } else {
                    drawPath(
                        path,
                        col,
                        style = Stroke(width = 3f, cap = StrokeCap.Round, join = StrokeJoin.Round),
                    )
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            history.windows.take(4).forEachIndexed { idx, w ->
                val col = palette[idx % palette.size]
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(7.dp).clip(CircleShape).background(col))
                    Spacer(Modifier.width(4.dp))
                    Text(w.title, color = JuiceColors.TextSecondary, fontSize = 11.sp)
                }
            }
        }
    }
}
