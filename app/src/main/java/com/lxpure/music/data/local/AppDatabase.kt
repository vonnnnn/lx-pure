package com.lxpure.music.data.local

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [
        FavoriteEntity::class,
        PlaylistEntity::class,
        PlaylistTrackEntity::class,
        HistoryEntity::class,
        UserApiEntity::class,
        DownloadEntity::class,
        SearchHistoryEntity::class,
        ListeningEventEntity::class,
        ListeningLegacySnapshotEntity::class,
        ListeningSnapshotMetaEntity::class
    ],
    version = 4,
    exportSchema = false
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun favoriteDao(): FavoriteDao
    abstract fun playlistDao(): PlaylistDao
    abstract fun historyDao(): HistoryDao
    abstract fun userApiDao(): UserApiDao
    abstract fun downloadDao(): DownloadDao
    abstract fun searchHistoryDao(): SearchHistoryDao
    abstract fun listeningEventDao(): ListeningEventDao
    abstract fun listeningLegacySnapshotDao(): ListeningLegacySnapshotDao

    companion object {
        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                // Add CASCADE ForeignKey(playlistId -> playlists.id) and trackId index while preserving all valid rows
                db.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS `playlist_tracks_new` (
                        `playlistId` INTEGER NOT NULL,
                        `trackId` TEXT NOT NULL,
                        `trackJson` TEXT NOT NULL,
                        `position` INTEGER NOT NULL,
                        `addedAt` INTEGER NOT NULL,
                        PRIMARY KEY(`playlistId`, `trackId`),
                        FOREIGN KEY(`playlistId`) REFERENCES `playlists`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE
                    )
                    """.trimIndent()
                )
                db.execSQL(
                    """
                    INSERT INTO `playlist_tracks_new` (`playlistId`, `trackId`, `trackJson`, `position`, `addedAt`)
                    SELECT pt.`playlistId`, pt.`trackId`, pt.`trackJson`, pt.`position`, pt.`addedAt`
                    FROM `playlist_tracks` pt
                    WHERE pt.`playlistId` IN (SELECT `id` FROM `playlists`)
                    """.trimIndent()
                )
                db.execSQL("DROP TABLE `playlist_tracks`")
                db.execSQL("ALTER TABLE `playlist_tracks_new` RENAME TO `playlist_tracks`")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_playlist_tracks_playlistId` ON `playlist_tracks` (`playlistId`)")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_playlist_tracks_trackId` ON `playlist_tracks` (`trackId`)")
            }
        }

        val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS `listening_events` (
                        `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                        `trackId` TEXT NOT NULL,
                        `title` TEXT NOT NULL,
                        `artist` TEXT NOT NULL,
                        `album` TEXT NOT NULL,
                        `coverUrl` TEXT,
                        `sourceCode` TEXT NOT NULL,
                        `durationMs` INTEGER NOT NULL,
                        `listenedMs` INTEGER NOT NULL,
                        `startedAt` INTEGER NOT NULL,
                        `dayKey` TEXT NOT NULL,
                        `monthKey` TEXT NOT NULL,
                        `year` INTEGER NOT NULL,
                        `hourOfDay` INTEGER NOT NULL
                    )
                    """.trimIndent()
                )
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_listening_events_year` ON `listening_events` (`year`)")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_listening_events_monthKey` ON `listening_events` (`monthKey`)")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_listening_events_dayKey` ON `listening_events` (`dayKey`)")
            }
        }

        val MIGRATION_3_4 = object : Migration(3, 4) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS `listening_legacy_snapshot` (
                        `trackId` TEXT NOT NULL,
                        `trackJson` TEXT NOT NULL,
                        `playCount` INTEGER NOT NULL,
                        `playedAt` INTEGER NOT NULL,
                        PRIMARY KEY(`trackId`)
                    )
                    """.trimIndent()
                )
                db.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS `listening_snapshot_meta` (
                        `id` INTEGER NOT NULL,
                        `initialized` INTEGER NOT NULL,
                        `snapshotYear` INTEGER NOT NULL,
                        `snapshotMonthKey` TEXT NOT NULL,
                        `snapshotTakenAt` INTEGER NOT NULL,
                        `clearedByUser` INTEGER NOT NULL,
                        PRIMARY KEY(`id`)
                    )
                    """.trimIndent()
                )
                db.execSQL(
                    """
                    INSERT OR REPLACE INTO `listening_legacy_snapshot` (`trackId`, `trackJson`, `playCount`, `playedAt`)
                    SELECT h.`trackId`, h.`trackJson`,
                        (h.`playCount` - COALESCE((SELECT COUNT(*) FROM `listening_events` le WHERE le.`trackId` = h.`trackId`), 0)) AS rem,
                        h.`playedAt`
                    FROM `play_history` h
                    WHERE (h.`playCount` - COALESCE((SELECT COUNT(*) FROM `listening_events` le WHERE le.`trackId` = h.`trackId`), 0)) > 0
                    """.trimIndent()
                )
                db.execSQL(
                    """
                    INSERT OR REPLACE INTO `listening_snapshot_meta` (`id`, `initialized`, `snapshotYear`, `snapshotMonthKey`, `snapshotTakenAt`, `clearedByUser`)
                    VALUES (
                        1,
                        1,
                        CAST(strftime('%Y', 'now', 'localtime') AS INTEGER),
                        strftime('%Y-%m', 'now', 'localtime'),
                        CAST(strftime('%s', 'now') AS INTEGER) * 1000,
                        0
                    )
                    """.trimIndent()
                )
            }
        }

        fun build(context: Context): AppDatabase =
            Room.databaseBuilder(context.applicationContext, AppDatabase::class.java, "lx_pure.db")
                .addMigrations(MIGRATION_1_2, MIGRATION_2_3, MIGRATION_3_4)
                .build()
    }
}
