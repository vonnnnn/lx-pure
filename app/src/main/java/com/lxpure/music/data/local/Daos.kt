package com.lxpure.music.data.local

import androidx.room.Dao
import androidx.room.Embedded
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Update
import kotlinx.coroutines.flow.Flow

@Dao
interface FavoriteDao {
    @Query("SELECT * FROM favorites ORDER BY addedAt DESC")
    fun observeAll(): Flow<List<FavoriteEntity>>

    @Query("SELECT * FROM favorites ORDER BY addedAt DESC")
    suspend fun getAllOnce(): List<FavoriteEntity>

    @Query("SELECT trackId FROM favorites")
    fun observeIds(): Flow<List<String>>

    @Query("SELECT EXISTS(SELECT 1 FROM favorites WHERE trackId = :trackId)")
    suspend fun isFavorite(trackId: String): Boolean

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: FavoriteEntity)

    @Query("DELETE FROM favorites WHERE trackId = :trackId")
    suspend fun delete(trackId: String)
}

@Dao
interface PlaylistDao {
    @Query("SELECT * FROM playlists ORDER BY createdAt DESC")
    fun observePlaylists(): Flow<List<PlaylistEntity>>

    @Query(
        """
        SELECT p.*, COUNT(pt.trackId) AS trackCount
        FROM playlists p
        LEFT JOIN playlist_tracks pt ON p.id = pt.playlistId
        GROUP BY p.id
        ORDER BY p.createdAt DESC
        """
    )
    fun observePlaylistsWithCounts(): Flow<List<PlaylistWithCountRow>>

    @Query("SELECT * FROM playlists WHERE id = :id LIMIT 1")
    suspend fun getById(id: Long): PlaylistEntity?

    @Query("SELECT COUNT(*) FROM playlists")
    suspend fun countAllPlaylists(): Int

    @Query("SELECT COUNT(*) FROM playlist_tracks")
    suspend fun countAllPlaylistTracks(): Int

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: PlaylistEntity): Long

    @Query("UPDATE playlists SET name = :name, coverUrl = :coverUrl WHERE id = :id")
    suspend fun updateMeta(id: Long, name: String, coverUrl: String?)

    @Query("DELETE FROM playlists WHERE id = :id")
    suspend fun deletePlaylist(id: Long)

    @Query("SELECT * FROM playlist_tracks WHERE playlistId = :playlistId ORDER BY position ASC, addedAt DESC")
    fun observeTracks(playlistId: Long): Flow<List<PlaylistTrackEntity>>

    @Query("SELECT * FROM playlist_tracks WHERE playlistId = :playlistId ORDER BY position ASC, addedAt DESC")
    suspend fun getTracksOnce(playlistId: Long): List<PlaylistTrackEntity>

    @Query("SELECT trackId FROM playlist_tracks WHERE playlistId = :playlistId")
    suspend fun getTrackIdsOnce(playlistId: Long): List<String>

    @Query("SELECT COALESCE(MAX(position), -1) FROM playlist_tracks WHERE playlistId = :playlistId")
    suspend fun getMaxPosition(playlistId: Long): Int

    @Query("SELECT COALESCE(MIN(position), 0) FROM playlist_tracks WHERE playlistId = :playlistId")
    suspend fun getMinPosition(playlistId: Long): Int

    @Query("SELECT COUNT(*) FROM playlist_tracks WHERE playlistId = :playlistId")
    fun observeTrackCount(playlistId: Long): Flow<Int>

    @Query("SELECT playlistId, COUNT(*) as count FROM playlist_tracks GROUP BY playlistId")
    fun observeAllTrackCounts(): Flow<List<PlaylistCountTuple>>

    @Query(
        """
        SELECT pt.playlistId
        FROM playlist_tracks pt
        INNER JOIN playlists p ON p.id = pt.playlistId
        WHERE pt.trackId = :trackId
        """
    )
    fun observePlaylistIdsContainingTrack(trackId: String): Flow<List<Long>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertTracks(tracks: List<PlaylistTrackEntity>)

    @Query("DELETE FROM playlist_tracks WHERE playlistId = :playlistId AND trackId = :trackId")
    suspend fun removeTrack(playlistId: Long, trackId: String)

    @Query("DELETE FROM playlist_tracks WHERE playlistId = :playlistId")
    suspend fun clearPlaylistTracks(playlistId: Long)
}

data class PlaylistWithCountRow(
    @Embedded val playlist: PlaylistEntity,
    val trackCount: Int
)

data class PlaylistCountTuple(
    val playlistId: Long,
    val count: Int
)

@Dao
interface HistoryDao {
    @Query("SELECT * FROM play_history ORDER BY playedAt DESC LIMIT 100")
    fun observeRecent(): Flow<List<HistoryEntity>>

    @Query("SELECT * FROM play_history ORDER BY playCount DESC, playedAt DESC")
    suspend fun getAllOnce(): List<HistoryEntity>

    @Query("SELECT * FROM play_history WHERE trackId = :trackId LIMIT 1")
    suspend fun getById(trackId: String): HistoryEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: HistoryEntity)

    @Query("DELETE FROM play_history WHERE trackId NOT IN (SELECT trackId FROM play_history ORDER BY playedAt DESC LIMIT :keepLimit)")
    suspend fun pruneOlderThan(keepLimit: Int = 200)

    @Query("DELETE FROM play_history")
    suspend fun clear()
}

@Dao
interface UserApiDao {
    @Query("SELECT * FROM user_apis ORDER BY priority ASC, addedAt ASC")
    fun observeAll(): Flow<List<UserApiEntity>>

    @Query("SELECT * FROM user_apis ORDER BY priority ASC, addedAt ASC")
    suspend fun getAllOnce(): List<UserApiEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: UserApiEntity)

    @Update
    suspend fun updateAll(entities: List<UserApiEntity>)

    @Query("UPDATE user_apis SET enabled = :enabled WHERE id = :id")
    suspend fun setEnabled(id: String, enabled: Boolean)

    @Query("DELETE FROM user_apis WHERE id = :id")
    suspend fun delete(id: String)
}

@Dao
interface DownloadDao {
    @Query("SELECT * FROM downloads ORDER BY updatedAt DESC")
    fun observeAll(): Flow<List<DownloadEntity>>

    @Query("SELECT * FROM downloads WHERE trackId = :trackId LIMIT 1")
    suspend fun getById(trackId: String): DownloadEntity?

    @Query("SELECT * FROM downloads WHERE status IN ('QUEUED', 'DOWNLOADING')")
    suspend fun getInProgressOnce(): List<DownloadEntity>

    @Query("SELECT * FROM downloads WHERE status = 'COMPLETED'")
    suspend fun getCompletedOnce(): List<DownloadEntity>

    @Query("SELECT COUNT(*) FROM downloads WHERE status = 'COMPLETED'")
    suspend fun countCompletedOnce(): Int

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: DownloadEntity)

    @Query("DELETE FROM downloads WHERE trackId = :trackId")
    suspend fun delete(trackId: String)
}

@Dao
interface SearchHistoryDao {
    @Query("SELECT * FROM search_history ORDER BY timestamp DESC LIMIT 15")
    fun observeRecent(): Flow<List<SearchHistoryEntity>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: SearchHistoryEntity)

    @Query("DELETE FROM search_history WHERE query NOT IN (SELECT query FROM search_history ORDER BY timestamp DESC LIMIT :keepLimit)")
    suspend fun pruneOlderThan(keepLimit: Int = 50)

    @Query("DELETE FROM search_history WHERE query = :query")
    suspend fun delete(query: String)

    @Query("DELETE FROM search_history")
    suspend fun clear()
}

@Dao
interface ListeningEventDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: ListeningEventEntity): Long

    @Query("SELECT id FROM listening_events WHERE trackId = :trackId AND startedAt = :startedAt LIMIT 1")
    suspend fun findIdBySession(trackId: String, startedAt: Long): Long?

    @Query("SELECT COUNT(*) FROM listening_events")
    suspend fun countAll(): Int

    @Query("SELECT * FROM listening_events ORDER BY startedAt DESC")
    suspend fun getAllOnce(): List<ListeningEventEntity>

    @Query("SELECT * FROM listening_events WHERE year = :year ORDER BY startedAt DESC")
    suspend fun getByYearOnce(year: Int): List<ListeningEventEntity>

    @Query("SELECT * FROM listening_events WHERE monthKey = :monthKey ORDER BY startedAt DESC")
    suspend fun getByMonthOnce(monthKey: String): List<ListeningEventEntity>

    @Query("SELECT * FROM listening_events WHERE dayKey = :dayKey ORDER BY startedAt DESC")
    suspend fun getByDayOnce(dayKey: String): List<ListeningEventEntity>

    @Query("DELETE FROM listening_events WHERE id NOT IN (SELECT id FROM listening_events ORDER BY startedAt DESC, id DESC LIMIT :keepLimit)")
    suspend fun pruneOlderThan(keepLimit: Int = 50_000)

    @Query("DELETE FROM listening_events")
    suspend fun clearAll()
}

@Dao
interface ListeningLegacySnapshotDao {
    @Query("SELECT * FROM listening_legacy_snapshot ORDER BY playCount DESC, playedAt DESC")
    suspend fun getAllOnce(): List<ListeningLegacySnapshotEntity>

    @Query("SELECT * FROM listening_snapshot_meta WHERE id = 1 LIMIT 1")
    suspend fun getMetaOnce(): ListeningSnapshotMetaEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertMeta(meta: ListeningSnapshotMetaEntity)

    @Query("DELETE FROM listening_legacy_snapshot")
    suspend fun clearAll()
}
