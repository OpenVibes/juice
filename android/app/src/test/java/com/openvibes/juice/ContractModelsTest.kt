package com.openvibes.juice

import com.openvibes.juice.data.AuthResult
import com.openvibes.juice.data.AuthState
import com.openvibes.juice.data.CupMode
import com.openvibes.juice.data.FeedResponse
import com.openvibes.juice.data.GarnishKind
import com.openvibes.juice.data.GlassDetail
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.HealthResponse
import com.openvibes.juice.data.HistoryResponse
import com.openvibes.juice.data.RefreshResponse
import com.openvibes.juice.data.Settings
import com.openvibes.juice.data.ShelfResponse
import com.openvibes.juice.data.User
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ContractModelsTest {
    @Test
    fun parsesHealthAndAuthShapes() {
        val h = HealthResponse.from(JSONObject("""{"app":"juice","version":"0.2.0","ok":true}"""))
        assertEquals("juice", h.app)
        assertEquals("0.2.0", h.version)
        assertTrue(h.ok)

        val st = AuthState.from(JSONObject("""{"has_owner":true,"registration_open":false,"signed_in":false}"""))
        assertTrue(st.hasOwner)
        assertFalse(st.registrationOpen)
        assertFalse(st.signedIn)

        val auth = AuthResult.from(
            JSONObject(
                """{"token":"jus_abc","user":{"id":1,"email":"you@example.com","name":"You","role":"owner","created_at":"2026-12-20T09:00:00Z"}}"""
            )
        )
        assertEquals("jus_abc", auth.token)
        assertEquals("you@example.com", auth.user.email)
        assertEquals("owner", auth.user.role)

        val me = User.from(JSONObject("""{"id":2,"email":"maya@example.com","name":"Maya","role":"member","created_at":"2026-12-20T09:00:00Z"}"""))
        assertEquals(2, me.id)
        assertEquals("Maya", me.name)
    }

    @Test
    fun parsesFullShelfWithAllGlassStates() {
        val raw = """
        {
          "now": "2026-12-20T10:00:00Z",
          "settings": {
            "low_percent": 20,
            "empty_text": "Juice khatam",
            "default_cup": "tightest",
            "show_accounts": true,
            "notify": {"empty": true, "refilled": true, "low": false, "error": true, "offline": false}
          },
          "computers": [
            {
              "id": 3,
              "name": "Studio Mac",
              "os": "macos",
              "client": "Juice.app 0.2.0",
              "last_seen": "2026-12-20T09:58:00Z",
              "online": true,
              "key_name": "mac",
              "glasses": [
                {
                  "id": "3:claude",
                  "computer_id": 3,
                  "provider_id": "claude",
                  "kind": "claude",
                  "name": "Claude Code",
                  "colors": ["#D97757"],
                  "garnish": "citrusWheel",
                  "account": "you@example.com",
                  "plan": "Max",
                  "windows": [
                    {"id":"five_hour","title":"5 hours","used_percent":58.0,"percent_left":42.0,"resets_at":"2026-12-20T12:13:00Z","window_minutes":300},
                    {"id":"week","title":"Week","used_percent":20.0,"percent_left":80.0,"resets_at":null,"window_minutes":null}
                  ],
                  "cup": "tightest",
                  "percent_left": 42.0,
                  "cup_window": "five_hour",
                  "resets_at": "2026-12-20T12:13:00Z",
                  "state": "ok",
                  "error": null,
                  "source": "Anthropic usage API",
                  "from_last_session": false,
                  "limit_reached": false,
                  "installed": true,
                  "fetched_at": "2026-12-20T09:58:00Z",
                  "hidden": false,
                  "order": 0,
                  "custom_name": "Work Claude"
                },
                {
                  "id": "3:antigravity",
                  "computer_id": 3,
                  "provider_id": "antigravity",
                  "kind": "antigravity",
                  "name": "Antigravity",
                  "colors": ["#3D4FD1", "#3FA9F5"],
                  "garnish": "starFruit",
                  "windows": [],
                  "cup": "short",
                  "percent_left": null,
                  "state": "error",
                  "error": "agy usage: not signed in",
                  "source": "agy",
                  "installed": true,
                  "hidden": true,
                  "order": 1,
                  "custom_name": null
                },
                {
                  "id": "3:opencode",
                  "computer_id": 3,
                  "provider_id": "opencode",
                  "kind": "opencode",
                  "name": "OpenCode",
                  "colors": ["#9AA3AE"],
                  "garnish": "cherry",
                  "windows": [],
                  "cup": "week",
                  "percent_left": null,
                  "state": "missing",
                  "error": null,
                  "installed": false,
                  "hidden": false,
                  "order": 2
                }
              ]
            }
          ]
        }
        """.trimIndent()
        val shelf = ShelfResponse.from(JSONObject(raw))
        assertEquals("2026-12-20T10:00:00Z", shelf.now)
        assertEquals("Juice khatam", shelf.settings.emptyText)
        assertTrue(shelf.settings.notify.error)
        assertFalse(shelf.settings.notify.low)
        assertEquals(1, shelf.computers.size)

        val mac = shelf.computers[0]
        assertTrue(mac.online)
        assertEquals(3, mac.glasses.size)
        assertEquals(2, shelf.allGlasses(includeHidden = false).size)

        val claude = mac.glasses[0]
        assertEquals("Work Claude", claude.displayName)
        assertEquals(GarnishKind.CITRUS_WHEEL, claude.garnish)
        assertEquals("#D97757", claude.primaryHex)
        assertNull(claude.secondaryHex)
        assertEquals(2, claude.windows.size)
        assertNull(claude.windows[1].resetsAt)
        assertNull(claude.windows[1].windowMinutes)
        assertEquals("5 hours", claude.cupWindowTitle)
        assertEquals(CupMode.TIGHTEST, claude.cup)

        val agy = mac.glasses[1]
        assertEquals(GlassState.ERROR, agy.state)
        assertEquals("#3D4FD1", agy.primaryHex)
        assertEquals("#3FA9F5", agy.secondaryHex)
        assertEquals(GarnishKind.STAR_FRUIT, agy.garnish)
        assertEquals(CupMode.SHORT, agy.cup)
        assertTrue(agy.hidden)

        val oc = mac.glasses[2]
        assertEquals(GlassState.MISSING, oc.state)
        assertFalse(oc.installed)
        assertEquals(CupMode.WEEK, oc.cup)
    }

    @Test
    fun parsesGlassDetailHistoryFeedRefreshAndSettings() {
        val detail = GlassDetail.from(
            JSONObject(
                """{
                  "id":"3:gemini","computer_id":3,"provider_id":"gemini","kind":"gemini","name":"Gemini",
                  "colors":["#7B5CF0","#4F8DF7"],"garnish":"berries","windows":[],"cup":"tightest",
                  "percent_left":0.0,"state":"empty","installed":true,"hidden":false,"order":0,
                  "computer":{"id":3,"name":"Studio Mac","os":"macos","client":"Juice.app 0.2.0","last_seen":"2026-12-20T09:59:00Z","online":true}
                }"""
            )
        )
        assertEquals("3:gemini", detail.glass.id)
        assertEquals(GlassState.EMPTY, detail.glass.state)
        assertEquals("Studio Mac", detail.computer.name)
        assertNotNull(detail.glass.percentLeft)

        val hist = HistoryResponse.from(
            JSONObject(
                """{"windows":[{"id":"five_hour","title":"5 hours","points":[
                  {"at":"2026-12-20T08:00:00Z","percent_left":80.0},
                  {"at":"2026-12-20T09:00:00Z","percent_left":42.5}
                ]}]}"""
            )
        )
        assertEquals(1, hist.windows.size)
        assertEquals(2, hist.windows[0].points.size)
        assertEquals(42.5, hist.windows[0].points[1].percentLeft, 0.001)

        val feed = FeedResponse.from(
            JSONObject(
                """{"events":[
                  {"id":91,"at":"2026-12-20T09:30:00Z","type":"empty","glass_id":"3:claude","computer_id":3,
                   "title":"Claude Code on Studio Mac is out of juice","body":"5 hours window · refills at 15:59",
                   "percent_left":0.0,"resets_at":"2026-12-20T15:59:00Z"},
                  {"id":92,"at":"2026-12-20T09:40:00Z","type":"computer_offline","glass_id":null,"computer_id":4,
                   "title":"Home Server went offline","body":"No report for 15 minutes","percent_left":null,"resets_at":null}
                ],"cursor":92}"""
            )
        )
        assertEquals(92L, feed.cursor)
        assertEquals(2, feed.events.size)
        assertEquals("3:claude", feed.events[0].glassId)
        assertNull(feed.events[1].glassId)
        assertNull(feed.events[1].percentLeft)

        val ref = RefreshResponse.from(JSONObject("""{"asked":[3,4]}"""))
        assertEquals(listOf(3, 4), ref.asked)

        val defaults = Settings.from(JSONObject("{}"))
        assertEquals(20, defaults.lowPercent)
        assertEquals("Juice is over", defaults.emptyText)
        assertTrue(defaults.notify.empty)
        assertTrue(defaults.notify.refilled)
        assertFalse(defaults.notify.low)
        assertFalse(defaults.notify.error)
        assertFalse(defaults.notify.offline)
    }
}
