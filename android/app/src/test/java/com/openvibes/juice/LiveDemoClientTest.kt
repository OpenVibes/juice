package com.openvibes.juice

import com.openvibes.juice.data.Api
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * Integration check against a live `juice demo --port 8984` server.
 * Skipped during normal `./build.sh test`; enabled when `-Djuice.demo.url=http://127.0.0.1:8984` is passed.
 */
class LiveDemoClientTest {
    @Test
    fun exercisesApiClientAgainstRealDemoServer() = runBlocking {
        val url = System.getProperty("juice.demo.url")?.takeIf { it.isNotBlank() }
        assumeTrue("Set -Djuice.demo.url to run live demo check", url != null)

        val base = Api.normalize(url!!)
        val anon = Api(base)

        val health = anon.health()
        assertTrue("health.ok", health.ok)
        assertEquals("juice", health.app)

        val authState = anon.authState()
        assertTrue("demo has owner", authState.hasOwner)
        assertFalse("anon not signed in", authState.signedIn)

        val login = anon.login("demo@example.com", "demo-password-1")
        assertTrue("session token prefix", login.token.startsWith("jus_"))
        assertEquals("demo@example.com", login.user.email)

        val api = Api(base, login.token)

        val me = api.me()
        assertEquals("demo@example.com", me.email)

        val shelf = api.shelf()
        assertTrue("demo has computers", shelf.computers.isNotEmpty())
        val firstGlass = shelf.allGlasses(includeHidden = true).firstOrNull()
        assertNotNull("demo has glasses", firstGlass)

        // Note: glass id contains ':' (e.g. "1:claude") — verify encoding round-trips through FastAPI!
        val detail = api.glass(firstGlass!!.id)
        assertEquals(firstGlass.id, detail.glass.id)
        assertEquals(firstGlass.computerId, detail.computer.id)

        val history = api.history(firstGlass.id, hours = 24)
        assertTrue("history parsed", history.windows.isNotEmpty() || firstGlass.windows.isEmpty())

        val feed = api.feed(since = null, limit = 50)
        assertTrue("demo feed has events", feed.events.isNotEmpty())
        assertTrue("demo feed cursor > 0", feed.cursor > 0)

        val refreshed = api.refresh(firstGlass.computerId)
        assertTrue("refresh asked computer", refreshed.asked.contains(firstGlass.computerId))

        val settings = api.settings()
        assertTrue("low_percent valid", settings.lowPercent in 1..99)
        val patched = api.patchSettings(showAccounts = settings.showAccounts)
        assertEquals(settings.showAccounts, patched.showAccounts)

        api.logout()
        println(
            "LIVE_DEMO_OK version=${health.version} computers=${shelf.computers.size} " +
                "glasses=${shelf.allGlasses(true).size} firstGlass=${firstGlass.id} " +
                "historyWindows=${history.windows.size} feedEvents=${feed.events.size} cursor=${feed.cursor} " +
                "asked=${refreshed.asked}"
        )
    }
}
