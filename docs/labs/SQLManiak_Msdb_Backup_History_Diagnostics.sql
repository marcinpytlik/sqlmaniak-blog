-- SQLManiak: slow msdb backup history diagnostic runbook
-- SQL Server 2019/2022. Use an authorized diagnostic account.
-- By default only read-only metadata and index inventory run.
-- Review optional diagnostic sections and replace example parameters first.
-- Optional counting/report queries may be expensive. Execute separately.
-- Retention example is commented out and requires approved cutoff and window.
-- No direct modifications to system tables or backup files.

-- Section 1
-- DECLARE @SessionId int = 0; -- Set the affected session ID.
-- 
-- IF @SessionId <= 0
--     THROW 50001, N'Set the affected session ID before running.', 1;
-- 
-- SELECT SYSDATETIMEOFFSET() AS ObservedAt,
--        s.session_id, s.status AS SessionStatus,
--        s.host_name, s.program_name, s.login_name,
--        s.open_transaction_count,
--        r.request_id, r.status AS RequestStatus, r.command,
--        DB_NAME(r.database_id) AS RequestDatabase,
--        r.start_time, r.cpu_time, r.total_elapsed_time,
--        r.logical_reads, r.reads, r.writes, r.row_count,
--        r.wait_type, r.wait_time, r.wait_resource,
--        r.blocking_session_id,
--        st.text AS BatchText
-- FROM sys.dm_exec_sessions AS s
-- LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = s.session_id
-- OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
-- WHERE s.session_id = @SessionId;
GO

-- Section 2
USE msdb;

SELECT OBJECT_SCHEMA_NAME(ps.object_id) AS SchemaName,
       OBJECT_NAME(ps.object_id) AS TableName,
       SUM(CASE WHEN ps.index_id IN (0,1)
                THEN ps.row_count ELSE 0 END) AS ApproxRows,
       SUM(ps.reserved_page_count) * 8.0 / 1024 AS ReservedMB,
       SUM(ps.used_page_count) * 8.0 / 1024 AS UsedMB
FROM sys.dm_db_partition_stats AS ps
WHERE ps.object_id IN
(
    OBJECT_ID(N'dbo.backupset'),
    OBJECT_ID(N'dbo.backupmediafamily'),
    OBJECT_ID(N'dbo.backupmediaset'),
    OBJECT_ID(N'dbo.backupfile'),
    OBJECT_ID(N'dbo.backupfilegroup'),
    OBJECT_ID(N'dbo.restorehistory'),
    OBJECT_ID(N'dbo.restorefile'),
    OBJECT_ID(N'dbo.restorefilegroup')
)
GROUP BY ps.object_id
ORDER BY ReservedMB DESC;

SELECT name, type_desc, size * 8.0 / 1024 AS FileSizeMB
FROM sys.database_files;

SELECT total_log_size_in_bytes / 1048576.0 AS LogSizeMB,
       used_log_space_in_bytes / 1048576.0 AS UsedLogMB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;
GO

-- Section 3
-- DECLARE @DatabaseName sysname = N'ExampleDatabase';
-- DECLARE @Since datetime = DATEADD(day, -7, GETDATE());
-- 
-- SET STATISTICS IO ON;
-- SET STATISTICS TIME ON;
-- 
-- SELECT TOP (100)
--        b.backup_set_id, b.database_name,
--        b.backup_start_date, b.backup_finish_date,
--        b.type, b.is_copy_only,
--        b.backup_size, b.compressed_backup_size
-- FROM msdb.dbo.backupset AS b
-- WHERE b.database_name = @DatabaseName
--   AND b.backup_finish_date >= @Since
-- ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC;
-- 
-- SET STATISTICS TIME OFF;
-- SET STATISTICS IO OFF;
GO

-- Section 4
-- DECLARE @DatabaseName sysname = N'ExampleDatabase';
-- DECLARE @Since datetime = DATEADD(day, -7, GETDATE());
-- 
-- ;WITH RecentBackupSets AS
-- (
--     SELECT TOP (100)
--            b.backup_set_id, b.media_set_id, b.database_name,
--            b.backup_start_date, b.backup_finish_date,
--            b.type, b.is_copy_only, b.has_backup_checksums,
--            b.backup_size, b.compressed_backup_size,
--            b.position
--     FROM msdb.dbo.backupset AS b
--     WHERE b.database_name = @DatabaseName
--       AND b.backup_finish_date >= @Since
--     ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC
-- )
-- SELECT b.*, m.family_sequence_number, m.mirror, m.physical_device_name
-- FROM RecentBackupSets AS b
-- LEFT JOIN msdb.dbo.backupmediafamily AS m
--     ON m.media_set_id = b.media_set_id
-- ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC,
--          m.mirror, m.family_sequence_number;
GO

-- Section 5
-- DECLARE @Since datetime = DATEADD(day, -30, GETDATE());
-- 
-- SELECT b.database_name,
--        MAX(CASE WHEN b.type = 'D' AND b.is_copy_only = 0
--                 THEN b.backup_finish_date END) AS LastRegularFullInWindow,
--        MAX(CASE WHEN b.type = 'I'
--                 THEN b.backup_finish_date END) AS LastDiffInWindow,
--        MAX(CASE WHEN b.type = 'L'
--                 THEN b.backup_finish_date END) AS LastLogInWindow
-- FROM msdb.dbo.backupset AS b
-- WHERE b.backup_finish_date >= @Since
--   AND b.type IN ('D', 'I', 'L')
-- GROUP BY b.database_name
-- ORDER BY b.database_name;
GO

-- Section 6
USE msdb;

SELECT OBJECT_NAME(i.object_id) AS TableName,
       i.name AS IndexName, i.type_desc, i.is_disabled,
       ic.key_ordinal, ic.is_included_column, ic.is_descending_key,
       c.name AS ColumnName
FROM sys.indexes AS i
LEFT JOIN sys.index_columns AS ic
    ON ic.object_id = i.object_id AND ic.index_id = i.index_id
LEFT JOIN sys.columns AS c
    ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id IN
      (OBJECT_ID(N'dbo.backupset'), OBJECT_ID(N'dbo.backupmediafamily'))
ORDER BY i.object_id, i.index_id, ic.is_included_column,
         ic.key_ordinal, ic.index_column_id;
GO

-- Section 7
-- -- Optional estimate. May scan large history tables.
-- -- Execute independently in a controlled time window.
-- DECLARE @Cutoff datetime = DATEADD(day, -180, GETDATE());
-- 
-- SELECT @Cutoff AS IllustrativeCutoff,
--        COUNT_BIG(*) AS BackupSetsOlderThanCutoff
-- FROM msdb.dbo.backupset
-- WHERE backup_finish_date < @Cutoff;
-- 
-- SELECT COUNT_BIG(*) AS RestoreEventsOlderThanCutoff
-- FROM msdb.dbo.restorehistory
-- WHERE restore_date < @Cutoff;
GO

-- Section 8
-- Example only. No deletion executes by default.
-- Confirm retention, archive, verified msdb backup and maintenance window.
-- USE msdb;
-- DECLARE @ApprovedCutoff datetime = '20260101';
-- EXEC dbo.sp_delete_backuphistory @oldest_date = @ApprovedCutoff;
GO
