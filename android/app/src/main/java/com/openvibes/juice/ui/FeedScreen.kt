package com.openvibes.juice.ui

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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.CloudDone
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.LocalBar
import androidx.compose.material.icons.outlined.NotificationsNone
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.data.FeedEvent
import com.openvibes.juice.data.JuiceFmt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FeedScreen(
    events: List<FeedEvent>,
    loading: Boolean,
    refreshing: Boolean,
    error: String?,
    onRefresh: () -> Unit,
    onOpenGlass: (String) -> Unit,
) {
    val ptrState = rememberPullToRefreshState()

    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = onRefresh,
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
        when {
            loading && events.isEmpty() -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = JuiceColors.Grapefruit, strokeWidth = 2.5.dp)
                }
            }
            events.isEmpty() -> {
                Box(
                    Modifier
                        .fillMaxSize()
                        .padding(28.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(
                            text = if (error != null) "Can't load feed" else "Quiet at the bar",
                            color = JuiceColors.Text,
                            fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = error ?: "Empty glasses, refills, and status changes show up here.",
                            color = JuiceColors.TextSecondary,
                            fontSize = 13.sp,
                        )
                    }
                }
            }
            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(events, key = { it.id }) { ev ->
                        FeedEventRow(
                            event = ev,
                            onClick = { ev.glassId?.let(onOpenGlass) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun FeedEventRow(event: FeedEvent, onClick: () -> Unit) {
    val (icon, tint) = when (event.type) {
        "empty" -> Icons.Outlined.LocalBar to JuiceColors.Grapefruit
        "refilled" -> Icons.Outlined.CheckCircle to JuiceColors.Mint
        "low" -> Icons.Outlined.WarningAmber to JuiceColors.Amber
        "error" -> Icons.Outlined.ErrorOutline to JuiceColors.Red
        "recovered" -> Icons.Outlined.CheckCircle to JuiceColors.Mint
        "computer_offline" -> Icons.Outlined.CloudOff to JuiceColors.Red
        "computer_online" -> Icons.Outlined.CloudDone to JuiceColors.Mint
        else -> Icons.Outlined.NotificationsNone to JuiceColors.TextSecondary
    }
    val clickable = !event.glassId.isNullOrBlank()

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(JuiceColors.Surface)
            .border(1.dp, JuiceColors.Hairline, RoundedCornerShape(14.dp))
            .then(if (clickable) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(14.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(tint.copy(alpha = 0.14f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = event.type, tint = tint, modifier = Modifier.size(18.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = event.title,
                color = JuiceColors.Text,
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
            )
            if (event.body.isNotBlank()) {
                Spacer(Modifier.height(3.dp))
                Text(
                    text = event.body,
                    color = JuiceColors.TextSecondary,
                    fontSize = 12.sp,
                )
            }
            val ago = JuiceFmt.ago(event.at)
            if (ago != null) {
                Spacer(Modifier.height(5.dp))
                Text(
                    text = ago,
                    color = JuiceColors.TextMuted,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                )
            }
        }
    }
}
