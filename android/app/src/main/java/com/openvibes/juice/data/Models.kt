package com.openvibes.juice.data

import org.json.JSONObject

data class HealthResponse(
    val app: String,
    val version: String,
    val ok: Boolean,
) {
    companion object {
        fun from(o: JSONObject) = HealthResponse(
            app = o.str("app"),
            version = o.str("version"),
            ok = o.bool("ok"),
        )
    }
}

data class AuthState(
    val hasOwner: Boolean,
    val registrationOpen: Boolean,
    val signedIn: Boolean,
) {
    companion object {
        fun from(o: JSONObject) = AuthState(
            hasOwner = o.bool("has_owner"),
            registrationOpen = o.bool("registration_open"),
            signedIn = o.bool("signed_in"),
        )
    }
}

data class User(
    val id: Int,
    val email: String,
    val name: String,
    val role: String,
    val createdAt: String,
) {
    companion object {
        fun from(o: JSONObject) = User(
            id = o.int("id"),
            email = o.str("email"),
            name = o.str("name"),
            role = o.str("role", "member"),
            createdAt = o.str("created_at"),
        )
    }
}

data class AuthResult(
    val token: String,
    val user: User,
) {
    companion object {
        fun from(o: JSONObject) = AuthResult(
            token = o.str("token"),
            user = User.from(o.obj("user")),
        )
    }
}

data class UsageWindow(
    val id: String,
    val title: String,
    val usedPercent: Double,
    val percentLeft: Double,
    val resetsAt: String?,
    val windowMinutes: Int?,
) {
    companion object {
        fun from(o: JSONObject) = UsageWindow(
            id = o.str("id"),
            title = o.str("title"),
            usedPercent = o.dbl("used_percent"),
            percentLeft = o.dbl("percent_left", 100.0 - o.dbl("used_percent")),
            resetsAt = o.optStr("resets_at"),
            windowMinutes = o.optIntOrNull("window_minutes"),
        )
    }
}

enum class GlassState(val wire: String) {
    OK("ok"),
    LOW("low"),
    EMPTY("empty"),
    ERROR("error"),
    MISSING("missing"),
    STALE("stale");

    companion object {
        fun from(raw: String): GlassState =
            entries.firstOrNull { it.wire == raw.lowercase() } ?: ERROR
    }
}

enum class GarnishKind(val wire: String) {
    CITRUS_WHEEL("citrusWheel"),
    MINT("mint"),
    BERRIES("berries"),
    STAR_FRUIT("starFruit"),
    LEMON_WEDGE("lemonWedge"),
    CHERRY("cherry"),
    NONE("none");

    companion object {
        fun from(raw: String): GarnishKind =
            entries.firstOrNull { it.wire.equals(raw, ignoreCase = true) } ?: NONE
    }
}

enum class CupMode(val wire: String, val label: String) {
    TIGHTEST("tightest", "Tightest"),
    SHORT("short", "Short"),
    WEEK("week", "Week");

    companion object {
        fun from(raw: String): CupMode =
            entries.firstOrNull { it.wire == raw.lowercase() } ?: TIGHTEST
    }
}

data class Glass(
    val id: String,
    val computerId: Int,
    val providerId: String,
    val kind: String,
    val name: String,
    val colors: List<String>,
    val garnish: GarnishKind,
    val account: String?,
    val plan: String?,
    val windows: List<UsageWindow>,
    val cup: CupMode,
    val percentLeft: Double?,
    val cupWindow: String?,
    val resetsAt: String?,
    val state: GlassState,
    val error: String?,
    val source: String,
    val fromLastSession: Boolean,
    val limitReached: Boolean,
    val installed: Boolean,
    val fetchedAt: String?,
    val hidden: Boolean,
    val order: Int,
    val customName: String?,
) {
    val displayName: String get() = customName?.takeIf { it.isNotBlank() } ?: name
    val primaryHex: String get() = colors.firstOrNull()?.takeIf { it.isNotBlank() } ?: "#FF6F91"
    val secondaryHex: String? get() = colors.getOrNull(1)?.takeIf { it.isNotBlank() }

    val isStale: Boolean get() = state == GlassState.STALE
    val isLow: Boolean get() = state == GlassState.LOW
    val isEmpty: Boolean get() = state == GlassState.EMPTY
    val isError: Boolean get() = state == GlassState.ERROR
    val isMissing: Boolean get() = state == GlassState.MISSING

    val cupWindowTitle: String?
        get() = cupWindow?.let { cw -> windows.firstOrNull { it.id == cw }?.title }

    companion object {
        fun from(o: JSONObject) = Glass(
            id = o.str("id"),
            computerId = o.int("computer_id"),
            providerId = o.str("provider_id"),
            kind = o.str("kind", "custom"),
            name = o.str("name"),
            colors = o.arr("colors").strings().ifEmpty { listOf("#FF6F91") },
            garnish = GarnishKind.from(o.str("garnish", "none")),
            account = o.optStr("account"),
            plan = o.optStr("plan"),
            windows = o.arr("windows").mapObjects(UsageWindow::from),
            cup = CupMode.from(o.str("cup", "tightest")),
            percentLeft = o.optDbl("percent_left"),
            cupWindow = o.optStr("cup_window"),
            resetsAt = o.optStr("resets_at"),
            state = GlassState.from(o.str("state", "ok")),
            error = o.optStr("error"),
            source = o.str("source"),
            fromLastSession = o.bool("from_last_session"),
            limitReached = o.bool("limit_reached"),
            installed = o.bool("installed", true),
            fetchedAt = o.optStr("fetched_at"),
            hidden = o.bool("hidden", false),
            order = o.int("order", 0),
            customName = o.optStr("custom_name"),
        )
    }
}

data class Computer(
    val id: Int,
    val name: String,
    val os: String,
    val client: String,
    val lastSeen: String?,
    val online: Boolean,
    val keyName: String?,
    val glasses: List<Glass> = emptyList(),
) {
    companion object {
        fun from(o: JSONObject) = Computer(
            id = o.int("id"),
            name = o.str("name"),
            os = o.str("os"),
            client = o.str("client"),
            lastSeen = o.optStr("last_seen"),
            online = o.bool("online", false),
            keyName = o.optStr("key_name"),
            glasses = if (o.has("glasses") && !o.isNull("glasses")) {
                o.arr("glasses").mapObjects(Glass::from)
            } else emptyList(),
        )
    }
}

data class NotifySettings(
    val empty: Boolean = true,
    val refilled: Boolean = true,
    val low: Boolean = false,
    val error: Boolean = false,
    val offline: Boolean = false,
) {
    fun toJson(): JSONObject = json(
        "empty" to empty,
        "refilled" to refilled,
        "low" to low,
        "error" to error,
        "offline" to offline,
    )

    companion object {
        fun from(o: JSONObject) = NotifySettings(
            empty = o.bool("empty", true),
            refilled = o.bool("refilled", true),
            low = o.bool("low", false),
            error = o.bool("error", false),
            offline = o.bool("offline", false),
        )
    }
}

data class Settings(
    val lowPercent: Int = 20,
    val emptyText: String = "Juice is over",
    val defaultCup: CupMode = CupMode.TIGHTEST,
    val showAccounts: Boolean = true,
    val notify: NotifySettings = NotifySettings(),
) {
    companion object {
        fun from(o: JSONObject) = Settings(
            lowPercent = o.int("low_percent", 20),
            emptyText = o.str("empty_text", "Juice is over"),
            defaultCup = CupMode.from(o.str("default_cup", "tightest")),
            showAccounts = o.bool("show_accounts", true),
            notify = o.optObj("notify")?.let(NotifySettings::from) ?: NotifySettings(),
        )
    }
}

data class ShelfResponse(
    val computers: List<Computer>,
    val settings: Settings,
    val now: String,
) {
    fun allGlasses(includeHidden: Boolean = true): List<Glass> =
        computers.flatMap { c ->
            if (includeHidden) c.glasses else c.glasses.filter { !it.hidden }
        }

    companion object {
        fun from(o: JSONObject) = ShelfResponse(
            computers = o.arr("computers").mapObjects(Computer::from),
            settings = Settings.from(o.obj("settings")),
            now = o.str("now"),
        )
    }
}

data class GlassDetail(
    val glass: Glass,
    val computer: Computer,
) {
    companion object {
        fun from(o: JSONObject) = GlassDetail(
            glass = Glass.from(o),
            computer = Computer.from(o.obj("computer")),
        )
    }
}

data class HistoryPoint(
    val at: String,
    val percentLeft: Double,
) {
    companion object {
        fun from(o: JSONObject) = HistoryPoint(
            at = o.str("at"),
            percentLeft = o.dbl("percent_left"),
        )
    }
}

data class HistoryWindow(
    val id: String,
    val title: String,
    val points: List<HistoryPoint>,
) {
    companion object {
        fun from(o: JSONObject) = HistoryWindow(
            id = o.str("id"),
            title = o.str("title"),
            points = o.arr("points").mapObjects(HistoryPoint::from),
        )
    }
}

data class HistoryResponse(
    val windows: List<HistoryWindow>,
) {
    companion object {
        fun from(o: JSONObject) = HistoryResponse(
            windows = o.arr("windows").mapObjects(HistoryWindow::from),
        )
    }
}

data class FeedEvent(
    val id: Long,
    val at: String,
    val type: String,
    val glassId: String?,
    val computerId: Int?,
    val title: String,
    val body: String,
    val percentLeft: Double?,
    val resetsAt: String?,
) {
    companion object {
        fun from(o: JSONObject) = FeedEvent(
            id = o.long("id"),
            at = o.str("at"),
            type = o.str("type"),
            glassId = o.optStr("glass_id"),
            computerId = o.optIntOrNull("computer_id"),
            title = o.str("title"),
            body = o.str("body"),
            percentLeft = o.optDbl("percent_left"),
            resetsAt = o.optStr("resets_at"),
        )
    }
}

data class FeedResponse(
    val events: List<FeedEvent>,
    val cursor: Long,
) {
    companion object {
        fun from(o: JSONObject) = FeedResponse(
            events = o.arr("events").mapObjects(FeedEvent::from),
            cursor = o.long("cursor"),
        )
    }
}

data class RefreshResponse(
    val asked: List<Int>,
) {
    companion object {
        fun from(o: JSONObject) = RefreshResponse(
            asked = o.arr("asked").ints(),
        )
    }
}
