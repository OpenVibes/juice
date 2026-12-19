package com.openvibes.juice.ui

import android.content.Intent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.BuildConfig
import com.openvibes.juice.data.Api
import com.openvibes.juice.data.AuthResult
import com.openvibes.juice.data.GarnishKind
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.RgbColor
import com.openvibes.juice.data.Store
import com.openvibes.juice.ui.painting.GlassFrame
import com.openvibes.juice.ui.painting.GlassGeo
import com.openvibes.juice.ui.painting.GlassPainter.drawGlassWithReflection
import kotlinx.coroutines.launch

@Composable
fun SignInScreen(
    store: Store,
    incomingIntent: Intent?,
    onSignedIn: (String, AuthResult) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var server by remember { mutableStateOf(store.server) }
    var email by remember { mutableStateOf(store.email) }
    var password by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var createMode by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var autoTried by remember { mutableStateOf(false) }

    fun submit() {
        if (busy) return
        error = null
        val base = try {
            val norm = Api.normalize(server)
            if (norm.isBlank()) throw IllegalArgumentException("Enter your Juice server address.")
            norm
        } catch (e: Exception) {
            error = e.message ?: "Invalid server address."
            return
        }
        val mail = email.trim()
        if (mail.isEmpty()) {
            error = "Enter your email."
            return
        }
        if (password.length < 10) {
            error = "Password must be at least 10 characters."
            return
        }
        busy = true
        scope.launch {
            try {
                val api = Api(base)
                val result = if (createMode) {
                    api.register(mail, password, name.takeIf { it.isNotBlank() })
                } else {
                    api.login(mail, password)
                }
                onSignedIn(base, result)
            } catch (e: Exception) {
                error = e.message ?: "Couldn't sign in."
            } finally {
                busy = false
            }
        }
    }

    // Debug-only hook: auto-fill & sign in with test_server, test_email, test_password.
    LaunchedEffect(incomingIntent) {
        if (!BuildConfig.DEBUG || autoTried) return@LaunchedEffect
        val ts = incomingIntent?.getStringExtra("test_server")?.takeIf { it.isNotBlank() } ?: return@LaunchedEffect
        val te = incomingIntent.getStringExtra("test_email")?.takeIf { it.isNotBlank() }
        val tp = incomingIntent.getStringExtra("test_password")?.takeIf { it.isNotBlank() }
        server = ts
        if (te != null) email = te
        if (tp != null) password = tp
        if (te != null && tp != null) {
            autoTried = true
            submit()
        }
    }

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = JuiceColors.Grapefruit,
        unfocusedBorderColor = JuiceColors.Hairline,
        focusedLabelColor = JuiceColors.Grapefruit,
        unfocusedLabelColor = JuiceColors.TextSecondary,
        focusedTextColor = JuiceColors.Text,
        unfocusedTextColor = JuiceColors.Text,
        cursorColor = JuiceColors.Grapefruit,
        focusedContainerColor = JuiceColors.Surface,
        unfocusedContainerColor = JuiceColors.Surface,
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(JuiceColors.Ground)
            .statusBarsPadding()
            .imePadding(),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 420.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            // Hero Juice glass
            Canvas(
                modifier = Modifier
                    .size(width = 136.dp, height = 160.dp)
            ) {
                val u = (size.height * 0.78f) / GlassGeo.PAINTED_HEIGHT
                val frame = GlassFrame(
                    id = "signin-hero",
                    state = GlassState.OK,
                    c1 = RgbColor.fromHex("#FF6F91"),
                    c2 = null,
                    garnish = GarnishKind.CITRUS_WHEEL,
                    emptyText = "Juice is over",
                    x = size.width / 2f,
                    baseY = size.height * 0.80f,
                    u = u,
                    level = 0.64f,
                    time = 3.3,
                    animated = false,
                )
                drawGlassWithReflection(frame, reflectionHeight = size.height * 0.18f)
            }
            Spacer(Modifier.height(6.dp))
            Text(
                text = "Juice",
                fontSize = 32.sp,
                fontWeight = FontWeight.Bold,
                color = JuiceColors.Text,
            )
            Text(
                text = "Every limit, by the glass.",
                fontSize = 14.sp,
                color = JuiceColors.Grapefruit,
            )
            Spacer(Modifier.height(28.dp))

            OutlinedTextField(
                value = server,
                onValueChange = { server = it; error = null },
                label = { Text("Server address") },
                placeholder = { Text("http://100.64.0.1:8980", color = JuiceColors.TextMuted) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next),
                colors = fieldColors,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(12.dp))
            if (createMode) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Name (optional)") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                    colors = fieldColors,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(12.dp))
            }
            OutlinedTextField(
                value = email,
                onValueChange = { email = it; error = null },
                label = { Text("Email") },
                placeholder = { Text("you@example.com", color = JuiceColors.TextMuted) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
                colors = fieldColors,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(12.dp))
            OutlinedTextField(
                value = password,
                onValueChange = { password = it; error = null },
                label = { Text("Password (min 10 characters)") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { submit() }),
                colors = fieldColors,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth(),
            )
            if (error != null) {
                Spacer(Modifier.height(12.dp))
                Text(
                    text = error!!,
                    color = JuiceColors.Red,
                    fontSize = 13.sp,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            Spacer(Modifier.height(20.dp))
            Button(
                onClick = ::submit,
                enabled = !busy,
                shape = RoundedCornerShape(12.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = JuiceColors.Grapefruit,
                    contentColor = Color(0xFF1A080D),
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(48.dp),
            ) {
                if (busy) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(20.dp),
                        strokeWidth = 2.dp,
                        color = Color(0xFF1A080D),
                    )
                } else {
                    Text(if (createMode) "Create account" else "Sign in", fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                }
            }
            Spacer(Modifier.height(10.dp))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                TextButton(onClick = { createMode = !createMode; error = null }) {
                    Text(
                        if (createMode) "I already have an account" else "Create first account",
                        color = JuiceColors.TextSecondary,
                        fontSize = 13.sp,
                    )
                }
            }
        }
    }
}
