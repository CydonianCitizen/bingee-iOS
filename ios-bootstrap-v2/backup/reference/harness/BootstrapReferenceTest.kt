package com.cydoniancitizen.bingee.data.importexport

import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.cydoniancitizen.bingee.core.model.MediaSource
import com.cydoniancitizen.bingee.core.model.MediaType
import com.cydoniancitizen.bingee.data.library.local.BingeeDatabase
import com.cydoniancitizen.bingee.data.settings.AppLanguage
import com.cydoniancitizen.bingee.data.settings.AppTheme
import com.cydoniancitizen.bingee.data.settings.DataStoreReleaseNotificationPreferences
import com.cydoniancitizen.bingee.data.settings.PortableUserPreferencesStore
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BootstrapReferenceTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val fixtures = InstrumentationRegistry.getInstrumentation().context.assets
    private val now = Instant.parse("2026-06-02T00:00:00Z")
    private val day = now.atZone(ZoneOffset.UTC).toLocalDate()

    @Test
    fun minimal() = capture("minimal")

    @Test
    fun full() = capture("full")

    private fun capture(profile: String) = runBlocking {
        withTimeout(60_000) {
            val seed = fixtures.open("bootstrap/$profile.json").use { it.readBytes() }
            val emitted = withDatabase { database ->
                val store = store(database)
                store.restore(validate(seed))
                verifyFacts(database, profile)
                store.createPortableBackup(now)
            }
            withDatabase { database ->
                val store = store(database)
                store.restore(validate(emitted))
                verifyFacts(database, profile)
                assertArrayEquals(emitted, store.createPortableBackup(now))
            }
            File(context.filesDir, "android-reference-$profile-v3.json").writeBytes(emitted)
        }
    }

    private suspend fun <T> withDatabase(block: suspend (BingeeDatabase) -> T): T {
        val database = Room.inMemoryDatabaseBuilder(context, BingeeDatabase::class.java).build()
        try {
            return block(database)
        } finally {
            database.close()
        }
    }

    private fun store(database: BingeeDatabase): BackupDataStore {
        val dao = database.portableSnapshotDao()
        return BackupDataStore(
            database,
            dao,
            database.releaseEventDao(),
            DataStoreReleaseNotificationPreferences(context, database, dao),
            PortableUserPreferencesStore(context, database, dao),
            RestoreGeneration()
        )
    }

    private fun validate(bytes: ByteArray): ValidatedBackupPlan {
        val parsed = BackupJsonCodec.parse(bytes.inputStream()) as BackupParseResult.Success
        return (BackupValidator.validate(parsed.document, day, now) as BackupValidationResult.Success).plan
    }

    private suspend fun verifyFacts(database: BingeeDatabase, profile: String) {
        val snapshot = database.portableSnapshotDao().readSnapshot()
        val events = database.releaseEventDao().observeActiveEvents(day).first()
        val continuation = database.libraryDao().observeContinueWatchingRows(MediaSource.TMDB, day).first()
        if (profile == "minimal") {
            assertTrue(snapshot.media.isEmpty())
            assertTrue(snapshot.memberships.isEmpty())
            assertTrue(events.isEmpty())
            assertTrue(continuation.isEmpty())
            return
        }

        val collision = snapshot.refs.filter { it.externalId == "1399" }
        assertEquals(setOf(MediaType.MOVIE, MediaType.SERIES), collision.map { it.mediaType }.toSet())
        assertEquals(2, collision.map { it.localMediaId }.toSet().size)
        val movie = snapshot.media.single { it.mediaType == MediaType.MOVIE }
        assertEquals("Luce 東京 🎬", movie.title)
        assertTrue(movie.isFavorite)
        assertEquals(97, movie.runtimeMinutes)
        assertFalse(snapshot.memberships.any { it.localMediaId == movie.localMediaId })
        assertEquals(9, snapshot.ratings.single { it.localMediaId == movie.localMediaId }.ratingValue)
        assertEquals(LocalDate.parse("2026-05-31"), snapshot.movieProgress.single().watchedDate)
        assertEquals(125001009, snapshot.movieProgress.single().watchedAt.nano)
        assertEquals(
            listOf("Dramma", "Etichetta legacy"),
            snapshot.genres.filter { it.localMediaId == movie.localMediaId }.sortedBy { it.genreOrder }.map { it.name }
        )

        val completion = snapshot.seriesProgress.single()
        assertEquals(LocalDate.parse("2026-06-01"), completion.watchedDate)
        assertEquals(125001000, completion.completedAt.nano)
        assertFalse(snapshot.memberships.any { it.localMediaId == completion.localMediaId })
        val abandoned = snapshot.seasons.single { it.externalId == "31" }
        assertEquals(2, abandoned.episodeCount)
        assertEquals(1, snapshot.episodes.count { it.localSeasonId == abandoned.localSeasonId })
        assertTrue(snapshot.seasons.single { it.externalId == "12" }.isKnownEmpty)
        assertTrue(snapshot.seasons.all { it.episodesFetchedAt == null })
        val special = snapshot.episodes.single { it.externalId == "100" }
        assertEquals(
            125001009,
            snapshot.episodeProgress.single {
                it.localEpisodeId == special.localEpisodeId
            }.watchedAt.nano
        )
        assertEquals(setOf("1399"), continuation.map { it.externalId }.toSet())
        assertTrue(events.any { it.subjectExternalId == "311" })
        val preferences = PortableUserPreferencesStore(context, database, database.portableSnapshotDao())
        val exported = preferences.current()
        assertEquals(AppLanguage.ITALIAN.name, exported.language)
        assertEquals(AppTheme.DARK.name, exported.theme)
        assertEquals(3, exported.notificationLeadDays)
        assertTrue(exported.hideEpisodeSpoilers)
    }
}
