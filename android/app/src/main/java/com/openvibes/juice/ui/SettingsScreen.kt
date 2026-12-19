package com.openvibes.juice.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.BuildConfig
import com.openvibes.juice.data.Api
import com.openvibes.juice.data.NotifySettings
import com.openvibes.juice.data.Settings
import com.openvibes.juice.data.Store
import com.openvibes.juice.service.LiveService
import com.openvibes.juice.service.Notifier
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

@Composable
fun SettingsScreen(
    api: Api,
    store: Store,
    settings: Settings,
    showHidden: Boolean,
    onToggleShowHidden: (Boolean) -> Unit,
    onSettingsUpdated: (Settings) -> Unit,
    onSignOut: () -> Unit,
    onShowSnack: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val notifier = remember { Notifier(context) }

    var livePolling by remember { mutableStateOf(store.livePolling) }
    var stickerText by remember(settings.emptyText) { mutableStateOf(settings.emptyText) }
    var lowThreshold by remember(settings.lowPercent) { mutableFloatStateOf(settings.lowPercent.toFloat()) }
    var busy by remember { mutableStateOf(false) }

    val notifPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) {}

    fun ensureNotifPermission() {
        if (Build.VERSION.SDK_INT >= 33 && !notifier.hasPermission() && !store.askedNotifications) {
            store.askedNotifications = true
            notifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    fun patch(
        lowPercent: Int? = null,
        emptyText: String? = null,
        showAccounts: Boolean? = null,
        notify: NotifySettings? = null,
    ) {
        scope.launch {
            busy = true
            try {
                val updated = api.patchSettings(
                    lowPercent = lowPercent,
                    emptyText = emptyText,
                    showAccounts = showAccounts,
                    notify = notify,
                )
                store.cachedSettings = updated
                onSettingsUpdated(updated)
            } catch (e: Exception) {
                onShowSnack(e.message ?: "Couldn't save settings")
            } finally {
                busy = false
            }
        }
    }

    LaunchedEffect(Unit) {
        runCatching { api.settings() }.onSuccess {
            store.cachedSettings = it
            onSettingsUpdated(it)
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(JuiceColors.Ground),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // Server & account
        item(key = "account") {
            SettingsCard("Account") {
                InfoRow("Server", store.server)
                Spacer(Modifier.height(8.dp))
                InfoRow("Email", store.email.ifBlank { "—" })
                if (store.userName.isNotBlank()) {
                    Spacer(Modifier.height(8.dp))
                    InfoRow("Name", store.userName)
                }
                Spacer(Modifier.height(14.dp))
                Button(
                    onClick = onSignOut,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = JuiceColors.SurfaceHigh,
                        contentColor = JuiceColors.Red,
                    ),
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text("Sign out", fontWeight = FontWeight.SemiBold)
                }
            }
        }

        // Notifications mirrored to server settings
        item(key = "notify") {
            val n = settings.notify
            SettingsCard("Notifications") {
                ToggleRow(
                    title = "Out of juice",
                    subtitle = "When a glass runs empty",
                    checked = n.empty,
                    enabled = !busy,
                    onChange = { ensureNotifPermission(); patch(notify = n.copy(empty = it)) },
                )
                DividerLine()
                ToggleRow(
                    title = "Refilled",
                    subtitle = "When an empty glass refills",
                    checked = n.refilled,
                    enabled = !busy,
                    onChange = { ensureNotifPermission(); patch(notify = n.copy(refilled = it)) },
                )
                DividerLine()
                ToggleRow(
                    title = "Low juice",
                    subtitle = "When a glass drops below ${settings.lowPercent}%",
                    checked = n.low,
                    enabled = !busy,
                    onChange = { ensureNotifPermission(); patch(notify = n.copy(low = it)) },
                )
                DividerLine()
                ToggleRow(
                    title = "Errors & recovery",
                    subtitle = "When a CLI stops or starts reporting",
                    checked = n.error,
                    enabled = !busy,
                    onChange = { ensureNotifPermission(); patch(notify = n.copy(error = it)) },
                )
                DividerLine()
                ToggleRow(
                    title = "Computer offline",
                    subtitle = "When a machine is silent for 15 minutes",
                    checked = n.offline,
                    enabled = !busy,
                    onChange = { ensureNotifPermission(); patch(notify = n.copy(offline = it)) },
                )
                DividerLine()
                ToggleRow(
                    title = "Live watching",
                    subtitle = "Poll every 30 s with a quiet notification",
                    checked = livePolling,
                    enabled = true,
                    onChange = { on ->
                        ensureNotifPermission()
                        livePolling = on
                        store.livePolling = on
                        LiveService.sync(context, on)
                    },
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    text = "Background checks run every 15 minutes without any push service.",
                    color = JuiceColors.TextMuted,
                    fontSize = 11.sp,
                )
            }
        }

        // Shelf display & thresholds
        item(key = "shelf") {
            SettingsCard("Shelf") {
                ToggleRow(
                    title = "Show accounts",
                    subtitle = "Show account email and plan under each glass",
                    checked = settings.showAccounts,
                    enabled = !busy,
                    onChange = { patch(showAccounts = it) },
                )
                DividerLine()
                ToggleRow(
                    title = "Show hidden glasses",
                    subtitle = "Display glasses hidden on this phone",
                    checked = showHidden,
                    enabled = true,
                    onChange = onToggleShowHidden,
                )
                DividerLine()
                Spacer(Modifier.height(6.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Low threshold", color = JuiceColors.Text, fontSize = 14.sp)
                    Text(
                        "${lowThreshold.roundToInt()}%",
                        color = JuiceColors.Grapefruit,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        fontFamily = FontFamily.Monospace,
                    )
                }
                Slider(
                    value = lowThreshold,
                    onValueChange = { lowThreshold = it },
                    onValueChangeFinished = { patch(lowPercent = lowThreshold.roundToInt()) },
                    valueRange = 5f..50f,
                    steps = 8,
                    colors = SliderDefaults.colors(
                        thumbColor = JuiceColors.Grapefruit,
                        activeTrackColor = JuiceColors.Grapefruit,
                        inactiveTrackColor = JuiceColors.SurfaceHigh,
                    ),
                )
                Spacer(Modifier.height(8.dp))
                Text("Empty sticker text", color = JuiceColors.Text, fontSize = 14.sp)
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("Juice is over", "Juice khatam").forEach { preset ->
                        val active = stickerText == preset
                        Text(
                            text = preset,
                            fontSize = 12.sp,
                            color = if (active) Color(0xFF1A080D) else JuiceColors.TextSecondary,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (active) JuiceColors.Grapefruit else JuiceColors.SurfaceHigh)
                                .clickable {
                                    stickerText = preset
                                    patch(emptyText = preset)
                                }
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                        )
                    }
                }
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = stickerText,
                        onValueChange = { stickerText = it },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedBorderColor = JuiceColors.Grapefruit,
                            unfocusedBorderColor = JuiceColors.Hairline,
                            focusedTextColor = JuiceColors.Text,
                            unfocusedTextColor = JuiceColors.Text,
                        ),
                    )
                    Spacer(Modifier.width(8.dp))
                    Button(
                        onClick = {
                            val t = stickerText.trim()
                            if (t.isNotEmpty()) patch(emptyText = t)
                        },
                        enabled = !busy && stickerText.trim() != settings.emptyText && stickerText.isNotBlank(),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = JuiceColors.Grapefruit,
                            contentColor = Color(0xFF1A080D),
                        ),
                        shape = RoundedCornerShape(10.dp),
                    ) {
                        Text("Save", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }

        item(key = "about") {
            Text(
                text = "Juice ${BuildConfig.VERSION_NAME} · Every limit, by the glass.",
                color = JuiceColors.TextMuted,
                fontSize = 11.sp,
                fontFamily = FontFamily.Monospace,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 8.dp),
            )
        }
    }
}

@Composable
private fun SettingsCard(title: String, content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(JuiceColors.Surface)
            .border(1.dp, JuiceColors.Hairline, RoundedCornerShape(16.dp))
            .padding(14.dp),
    ) {
        Text(
            text = title,
            color = JuiceColors.Grapefruit,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
        )
        Spacer(Modifier.height(10.dp))
        content()
    }
}

@Composable
private fun InfoRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, color = JuiceColors.TextSecondary, fontSize = 13.sp)
        Text(value, color = JuiceColors.Text, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun ToggleRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    enabled: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, color = JuiceColors.Text, fontSize = 14.sp)
            Text(subtitle, color = JuiceColors.TextMuted, fontSize = 11.sp)
        }
        Spacer(Modifier.width(10.dp))
        Switch(
            checked = checked,
            enabled = enabled,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color(0xFF1A080D),
                checkedTrackColor = JuiceColors.Grapefruit,
                uncheckedThumbColor = JuiceColors.TextSecondary,
                uncheckedTrackColor = JuiceColors.SurfaceHigh,
            ),
        )
    }
}

@Composable
private fun DividerLine() {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            .height(0.5.dp)
            .background(JuiceColors.Hairline),
    )
}
