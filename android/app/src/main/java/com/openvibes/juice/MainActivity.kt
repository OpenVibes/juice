package com.openvibes.juice

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.DynamicFeed
import androidx.compose.material.icons.outlined.LocalBar
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.openvibes.juice.data.Api
import com.openvibes.juice.data.ApiError
import com.openvibes.juice.data.FeedEvent
import com.openvibes.juice.data.Settings
import com.openvibes.juice.data.ShelfResponse
import com.openvibes.juice.data.Store
import com.openvibes.juice.data.StreamEvent
import com.openvibes.juice.service.FeedWorker
import com.openvibes.juice.service.LiveService
import com.openvibes.juice.ui.FeedScreen
import com.openvibes.juice.ui.GlassScreen
import com.openvibes.juice.ui.JuiceColors
import com.openvibes.juice.ui.JuiceTheme
import com.openvibes.juice.ui.SettingsScreen
import com.openvibes.juice.ui.ShelfScreen
import com.openvibes.juice.ui.SignInScreen
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.retryWhen
import kotlinx.coroutines.launch

sealed class Route {
    data object Shelf : Route()
    data object Feed : Route()
    data object Settings : Route()
    data class GlassDetail(val glassId: String) : Route()
}

class MainActivity : ComponentActivity() {
    private var pendingIntent by mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingIntent = intent

        setContent {
            val app = application as JuiceApp
            val store = app.store
            val scope = rememberCoroutineScope()

            JuiceTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = JuiceColors.Ground) {
                    var api by remember { mutableStateOf(store.api()) }

                    // In debug builds, switch session cleanly if test_server / test_email differs
                    LaunchedEffect(pendingIntent) {
                        if (BuildConfig.DEBUG && api != null && pendingIntent?.hasExtra("test_server") == true) {
                            val ts = runCatching { Api.normalize(pendingIntent?.getStringExtra("test_server").orEmpty()) }.getOrNull()
                            val te = pendingIntent?.getStringExtra("test_email").orEmpty().trim()
                            if ((ts != null && ts != store.server) || (te.isNotEmpty() && te != store.email)) {
                                store.clearSession()
                                app.feedSync.reset()
                                api = null
                            }
                        }
                    }

                    if (api == null) {
                        SignInScreen(
                            store = store,
                            incomingIntent = pendingIntent,
                            onSignedIn = { base, result ->
                                store.saveSession(base, result)
                                api = store.api()
                                FeedWorker.schedule(this@MainActivity)
                                scope.launch { app.feedSync.prime() }
                            },
                        )
                    } else {
                        key(api) {
                            JuiceShell(
                                app = app,
                                api = api!!,
                                store = store,
                                incomingIntent = pendingIntent,
                                onIntentConsumed = { pendingIntent = null },
                                onLogout = {
                                    val oldApi = api
                                    scope.launch { oldApi?.logout() }
                                    FeedWorker.cancel(this@MainActivity)
                                    LiveService.sync(this@MainActivity, false)
                                    app.notifier.cancelAll()
                                    app.feedSync.reset()
                                    store.clearSession()
                                    api = null
                                    pendingIntent = null
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingIntent = intent
    }

    companion object {
        const val EXTRA_OPEN_GLASS = "open_glass_id"
        const val EXTRA_OPEN_TAB = "open_tab"
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun JuiceShell(
    app: JuiceApp,
    api: Api,
    store: Store,
    incomingIntent: Intent?,
    onIntentConsumed: () -> Unit,
    onLogout: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val snackbar = remember { SnackbarHostState() }

    var route by remember { mutableStateOf<Route>(Route.Shelf) }
    var previousTab by remember { mutableStateOf<Route>(Route.Shelf) }

    var shelf by remember { mutableStateOf<ShelfResponse?>(null) }
    var shelfLoading by remember { mutableStateOf(true) }
    var shelfRefreshing by remember { mutableStateOf(false) }
    var refreshingComputerIds by remember { mutableStateOf<Set<Int>>(emptySet()) }
    var shelfError by remember { mutableStateOf<String?>(null) }

    var feedEvents by remember { mutableStateOf<List<FeedEvent>>(emptyList()) }
    var feedLoading by remember { mutableStateOf(true) }
    var feedRefreshing by remember { mutableStateOf(false) }
    var feedError by remember { mutableStateOf<String?>(null) }

    var settings by remember { mutableStateOf(store.cachedSettings) }
    var showHidden by remember { mutableStateOf(store.showHidden) }

    fun showSnack(msg: String) {
        scope.launch { snackbar.showSnackbar(msg, duration = SnackbarDuration.Short) }
    }

    suspend fun loadShelf(showSpinner: Boolean = false) {
        if (showSpinner && shelf == null) shelfLoading = true
        shelfError = null
        try {
            val res = api.shelf()
            shelf = res
            settings = res.settings
            store.cachedSettings = res.settings
        } catch (e: ApiError) {
            if (e.code == 401) {
                onLogout()
                return
            }
            shelfError = e.message
        } catch (e: Exception) {
            shelfError = e.message ?: "Can't reach the server."
        } finally {
            shelfLoading = false
        }
    }

    suspend fun loadFeed(showSpinner: Boolean = false) {
        if (showSpinner && feedEvents.isEmpty()) feedLoading = true
        feedError = null
        try {
            val res = api.feed(since = null, limit = 50)
            // Server returns oldest → newest; show newest first in UI.
            feedEvents = res.events.asReversed()
        } catch (e: ApiError) {
            if (e.code == 401) {
                onLogout()
                return
            }
            feedError = e.message
        } catch (e: Exception) {
            feedError = e.message ?: "Can't load feed."
        } finally {
            feedLoading = false
        }
    }

    fun triggerRefresh(computerId: Int?) {
        scope.launch {
            if (computerId == null) {
                shelfRefreshing = true
            } else {
                refreshingComputerIds = refreshingComputerIds + computerId
            }
            try {
                api.refresh(computerId)
                // Wait briefly for reporters to land their new readings, then reload.
                delay(1600L)
                loadShelf()
                loadFeed()
            } catch (e: ApiError) {
                if (e.code == 401) {
                    onLogout()
                    return@launch
                }
                showSnack(e.message ?: "Refresh failed")
            } catch (e: Exception) {
                showSnack(e.message ?: "Refresh failed")
            } finally {
                if (computerId == null) {
                    shelfRefreshing = false
                } else {
                    refreshingComputerIds = refreshingComputerIds - computerId
                }
            }
        }
    }

    fun openTab(tab: Route) {
        previousTab = tab
        route = tab
    }

    fun openGlass(glassId: String) {
        if (route !is Route.GlassDetail) previousTab = route
        route = Route.GlassDetail(glassId)
    }

    // Initial load + live SSE stream while the app is started
    LaunchedEffect(api) {
        launch { loadShelf(showSpinner = true) }
        launch { loadFeed(showSpinner = true) }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            api.eventsStream()
                .retryWhen { cause, _ ->
                    if (cause is ApiError && cause.code == 401) {
                        onLogout()
                        false
                    } else {
                        delay(5000L)
                        true
                    }
                }
                .catch { }
                .collect { ev ->
                    when (ev) {
                        is StreamEvent.Connected -> Unit
                        is StreamEvent.ShelfChanged -> launch { loadShelf() }
                        is StreamEvent.Feed -> {
                            val list = feedEvents.toMutableList()
                            if (list.none { it.id == ev.event.id }) {
                                list.add(0, ev.event)
                                feedEvents = list
                            }
                            launch { app.feedSync.markSeen(ev.event.id) }
                        }
                    }
                }
        }
    }

    // Handle notification taps and debug-only intent hooks
    LaunchedEffect(incomingIntent, api) {
        val intent = incomingIntent ?: return@LaunchedEffect

        val notifGlass = intent.getStringExtra(MainActivity.EXTRA_OPEN_GLASS)
        if (!notifGlass.isNullOrBlank()) {
            openGlass(notifGlass)
            onIntentConsumed()
            return@LaunchedEffect
        }
        val notifTab = intent.getStringExtra(MainActivity.EXTRA_OPEN_TAB)
        if (notifTab == "feed") {
            openTab(Route.Feed)
            onIntentConsumed()
            return@LaunchedEffect
        }

        if (BuildConfig.DEBUG) {
            if (intent.getStringExtra("test_feed") == "1") {
                FeedWorker.runOnce(context)
                showSnack("Feed check triggered")
            }
            val open = intent.getStringExtra("test_open")
            if (!open.isNullOrBlank()) {
                when {
                    open == "shelf" -> openTab(Route.Shelf)
                    open == "feed" -> openTab(Route.Feed)
                    open == "settings" -> openTab(Route.Settings)
                    open.startsWith("glass:") -> {
                        val arg = open.substringAfter("glass:")
                        if (arg == "first") {
                            val first = shelf?.allGlasses(includeHidden = true)?.firstOrNull()?.id
                                ?: runCatching { api.shelf().allGlasses(includeHidden = true).firstOrNull()?.id }.getOrNull()
                            if (first != null) openGlass(first)
                        } else if (arg.isNotBlank()) {
                            openGlass(arg)
                        }
                    }
                }
            }
        }
        onIntentConsumed()
    }

    BackHandler(enabled = route is Route.GlassDetail || route != Route.Shelf) {
        route = if (route is Route.GlassDetail) previousTab else Route.Shelf
    }

    val isDetail = route is Route.GlassDetail

    Scaffold(
        containerColor = JuiceColors.Ground,
        snackbarHost = { SnackbarHost(snackbar) },
        topBar = {
            if (!isDetail) {
                TopAppBar(
                    colors = TopAppBarDefaults.topAppBarColors(
                        containerColor = JuiceColors.Ground,
                        titleContentColor = JuiceColors.Text,
                    ),
                    title = {
                        Text(
                            text = when (route) {
                                Route.Shelf -> "Juice"
                                Route.Feed -> "Feed"
                                Route.Settings -> "Settings"
                                else -> "Juice"
                            },
                            fontSize = 22.sp,
                            fontWeight = FontWeight.Bold,
                            color = JuiceColors.Text,
                        )
                    },
                )
            }
        },
        bottomBar = {
            if (!isDetail) {
                NavigationBar(
                    containerColor = JuiceColors.Surface,
                    tonalElevation = 0.dp,
                ) {
                    val tabs = listOf(
                        Triple(Route.Shelf, "Shelf", Icons.Outlined.LocalBar),
                        Triple(Route.Feed, "Feed", Icons.Outlined.DynamicFeed),
                        Triple(Route.Settings, "Settings", Icons.Outlined.Settings),
                    )
                    tabs.forEach { (r, label, icon) ->
                        val selected = route == r
                        NavigationBarItem(
                            selected = selected,
                            onClick = { openTab(r) },
                            icon = { Icon(icon, contentDescription = label) },
                            label = { Text(label, maxLines = 1) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = JuiceColors.Grapefruit,
                                selectedTextColor = JuiceColors.Grapefruit,
                                unselectedIconColor = JuiceColors.TextMuted,
                                unselectedTextColor = JuiceColors.TextMuted,
                                indicatorColor = JuiceColors.Grapefruit.copy(alpha = 0.14f),
                            ),
                        )
                    }
                }
            }
        },
    ) { padding ->
        Box(
            modifier = if (isDetail) {
                Modifier
                    .fillMaxSize()
                    .background(JuiceColors.Ground)
                    .statusBarsPadding()
                    .navigationBarsPadding()
            } else {
                Modifier
                    .fillMaxSize()
                    .padding(padding)
            },
        ) {
            when (val r = route) {
                Route.Shelf -> ShelfScreen(
                    shelf = shelf,
                    recentEvents = feedEvents,
                    showHidden = showHidden,
                    loading = shelfLoading,
                    refreshing = shelfRefreshing,
                    refreshingComputerIds = refreshingComputerIds,
                    error = shelfError,
                    onPullRefresh = { triggerRefresh(null) },
                    onRefreshComputer = { cid -> triggerRefresh(cid) },
                    onOpenGlass = ::openGlass,
                    onOpenFeed = { openTab(Route.Feed) },
                )
                Route.Feed -> FeedScreen(
                    events = feedEvents,
                    loading = feedLoading,
                    refreshing = feedRefreshing,
                    error = feedError,
                    onRefresh = {
                        scope.launch {
                            feedRefreshing = true
                            loadFeed()
                            feedRefreshing = false
                        }
                    },
                    onOpenGlass = ::openGlass,
                )
                Route.Settings -> SettingsScreen(
                    api = api,
                    store = store,
                    settings = settings,
                    showHidden = showHidden,
                    onToggleShowHidden = {
                        showHidden = it
                        store.showHidden = it
                    },
                    onSettingsUpdated = { updated ->
                        settings = updated
                        shelf = shelf?.copy(settings = updated)
                    },
                    onSignOut = onLogout,
                    onShowSnack = ::showSnack,
                )
                is Route.GlassDetail -> {
                    val initial = shelf?.allGlasses(includeHidden = true)?.firstOrNull { it.id == r.glassId }
                    GlassScreen(
                        api = api,
                        glassId = r.glassId,
                        emptyText = settings.emptyText,
                        initialGlass = initial,
                        onBack = { route = previousTab },
                        onGlassChanged = { scope.launch { loadShelf() } },
                        onShowSnack = ::showSnack,
                    )
                }
            }
        }
    }
}
