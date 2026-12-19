package com.openvibes.juice.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.data.Computer
import com.openvibes.juice.data.FeedEvent
import com.openvibes.juice.data.JuiceFmt
import com.openvibes.juice.data.ShelfResponse
import java.time.Instant
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShelfScreen(
    shelf: ShelfResponse?,
    recentEvents: List<FeedEvent>,
    showHidden: Boolean,
    loading: Boolean,
    refreshing: Boolean,
    refreshingComputerIds: Set<Int>,
    error: String?,
    onPullRefresh: () -> Unit,
    onRefreshComputer: (Int) -> Unit,
    onOpenGlass: (String) -> Unit,
    onOpenFeed: () -> Unit,
) {
    // Gentle 12 fps animation clock for waves & rising bubbles (calm, low CPU/battery)
    var animTime by remember { mutableDoubleStateOf(3.3) }
    LaunchedEffect(Unit) {
        val start = System.nanoTime()
        while (true) {
            animTime = 3.3 + (System.nanoTime() - start) / 1_000_000_000.0
            delay(80L)
        }
    }

    val ptrState = rememberPullToRefreshState()
    val now = remember(shelf?.now) { JuiceFmt.parseIso(shelf?.now) ?: Instant.now() }

    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = onPullRefresh,
        state = ptrState,
        modifier = Modifier
            .fillMaxSize()
            .background(JuiceColors.Ground),
        indicator = {
            PullToRefreshDefaults.Indicator(
                state = ptrState,
                isRefreshing = refreshing,
                containerColor = JuiceColors.SurfaceHigh,
                color = JuiceColors.Grapefruit,
                modifier = Modifier.align(Alignment.TopCenter),
            )
        },
    ) {
        if (shelf == null && loading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = JuiceColors.Grapefruit, strokeWidth = 2.5.dp)
            }
            return@PullToRefreshBox
        }

        if (shelf == null && error != null) {
            Box(
                Modifier
                    .fillMaxSize()
                    .padding(28.dp),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Can't reach the server", color = JuiceColors.Text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(6.dp))
                    Text(error, color = JuiceColors.TextSecondary, fontSize = 13.sp)
                    Spacer(Modifier.height(14.dp))
                    Text(
                        "Pull down to try again",
                        color = JuiceColors.Grapefruit,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
            return@PullToRefreshBox
        }

        val s = shelf ?: return@PullToRefreshBox
        val emptyText = s.settings.emptyText
        val showAccounts = s.settings.showAccounts

        BoxWithConstraints(Modifier.fillMaxSize()) {
            val cols = if (maxWidth >= 600.dp) 3 else 2

            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                if (error != null) {
                    item(key = "err-banner") {
                        Text(
                            text = error,
                            color = JuiceColors.Amber,
                            fontSize = 12.sp,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(JuiceColors.Surface)
                                .border(1.dp, JuiceColors.Amber.copy(alpha = 0.35f), RoundedCornerShape(10.dp))
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                        )
                    }
                }

                if (recentEvents.isNotEmpty()) {
                    item(key = "feed-strip") {
                        RecentStrip(
                            events = recentEvents.take(3),
                            onOpenFeed = onOpenFeed,
                            onOpenGlass = onOpenGlass,
                        )
                    }
                }

                if (s.computers.isEmpty()) {
                    item(key = "empty-shelf") {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 48.dp, horizontal = 24.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Text("No computers yet", color = JuiceColors.Text, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                            Spacer(Modifier.height(8.dp))
                            Text(
                                "Connect a computer with Juice.app or reporter.py using a reporter key from the web app.",
                                color = JuiceColors.TextSecondary,
                                fontSize = 13.sp,
                            )
                        }
                    }
                } else {
                    for (computer in s.computers) {
                        item(key = "computer-${computer.id}") {
                            ComputerSection(
                                computer = computer,
                                cols = cols,
                                showHidden = showHidden,
                                emptyText = emptyText,
                                showAccounts = showAccounts,
                                time = animTime,
                                now = now,
                                refreshing = computer.id in refreshingComputerIds,
                                onRefresh = { onRefreshComputer(computer.id) },
                                onOpenGlass = onOpenGlass,
                            )
                        }
                    }
                }

                item(key = "bottom-pad") { Spacer(Modifier.height(12.dp)) }
            }
        }
    }
}

@Composable
private fun RecentStrip(
    events: List<FeedEvent>,
    onOpenFeed: () -> Unit,
    onOpenGlass: (String) -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(JuiceColors.Surface)
            .border(1.dp, JuiceColors.Hairline, RoundedCornerShape(12.dp))
            .padding(vertical = 6.dp),
    ) {
        events.forEachIndexed { idx, ev ->
            val dot = when (ev.type) {
                "empty" -> JuiceColors.Grapefruit
                "refilled", "computer_online" -> JuiceColors.Mint
                "low", "error" -> JuiceColors.Amber
                "computer_offline" -> JuiceColors.Red
                else -> JuiceColors.TextSecondary
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable {
                        if (!ev.glassId.isNullOrBlank()) onOpenGlass(ev.glassId) else onOpenFeed()
                    }
                    .padding(horizontal = 12.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(6.dp)
                        .clip(CircleShape)
                        .background(dot),
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = ev.title,
                    color = JuiceColors.Text,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                val ago = JuiceFmt.ago(ev.at)
                if (ago != null) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = ago,
                        color = JuiceColors.TextMuted,
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                    )
                }
            }
            if (idx < events.lastIndex) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp)
                        .height(0.5.dp)
                        .background(JuiceColors.Hairline),
                )
            }
        }
    }
}

@Composable
private fun ComputerSection(
    computer: Computer,
    cols: Int,
    showHidden: Boolean,
    emptyText: String,
    showAccounts: Boolean,
    time: Double,
    now: Instant,
    refreshing: Boolean,
    onRefresh: () -> Unit,
    onOpenGlass: (String) -> Unit,
) {
    val visibleGlasses = remember(computer.glasses, showHidden) {
        if (showHidden) computer.glasses else computer.glasses.filter { !it.hidden }
    }
    val osIcon = when (computer.os.lowercase()) {
        "macos" -> Icons.Outlined.LaptopMac
        "linux" -> Icons.Outlined.Dns
        else -> Icons.Outlined.Computer
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFF1D1318), Color(0xFF171013), Color(0xFF130E10)),
                )
            )
            .border(1.dp, JuiceColors.Hairline, RoundedCornerShape(18.dp))
            .padding(top = 12.dp, bottom = 10.dp),
    ) {
        // Computer header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 14.dp, end = 6.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                osIcon,
                contentDescription = computer.os,
                tint = JuiceColors.TextSecondary,
                modifier = Modifier.size(18.dp),
            )
            Spacer(Modifier.width(8.dp))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = computer.name,
                        color = JuiceColors.Text,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.width(8.dp))
                    Box(
                        Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(if (computer.online) JuiceColors.Mint else JuiceColors.TextMuted),
                    )
                }
                val updated = JuiceFmt.ago(computer.lastSeen, now)
                val statusLine = when {
                    !computer.online && updated != null -> "offline · last seen $updated"
                    updated != null -> "updated $updated"
                    else -> if (computer.online) "online" else "offline"
                }
                Text(
                    text = statusLine,
                    color = JuiceColors.TextMuted,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                )
            }
            IconButton(onClick = onRefresh, enabled = !refreshing) {
                if (refreshing) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                        color = JuiceColors.Grapefruit,
                    )
                } else {
                    Icon(Icons.Outlined.Refresh, contentDescription = "Refresh ${computer.name}", tint = JuiceColors.TextSecondary)
                }
            }
        }

        if (visibleGlasses.isEmpty()) {
            Text(
                text = "No visible glasses on this computer.",
                color = JuiceColors.TextMuted,
                fontSize = 12.sp,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 18.dp),
            )
        } else {
            val rows = visibleGlasses.chunked(cols)
            rows.forEachIndexed { rowIdx, rowGlasses ->
                Box(modifier = Modifier.fillMaxWidth()) {
                    // Subtle wooden/slate bar surface behind the lower half of each row
                    Column(modifier = Modifier.fillMaxWidth()) {
                        Spacer(Modifier.height(142.dp))
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(1.dp)
                                .background(JuiceColors.CounterEdge.copy(alpha = 0.65f)),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(106.dp)
                                .background(
                                    Brush.verticalGradient(
                                        listOf(Color(0xFF23181C), Color(0xFF171013)),
                                    )
                                ),
                        )
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        for (g in rowGlasses) {
                            GlassShelfItem(
                                glass = g,
                                emptyText = emptyText,
                                showAccounts = showAccounts,
                                time = time,
                                now = now,
                                onClick = { onOpenGlass(g.id) },
                                modifier = Modifier.weight(1f),
                                canvasHeight = 186.dp,
                            )
                        }
                        repeat(cols - rowGlasses.size) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
                if (rowIdx < rows.lastIndex) {
                    Spacer(Modifier.height(6.dp))
                }
            }
        }
    }
}
