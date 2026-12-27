/* SQLManiak - index rebuild capacity audit (SQL Server 2019/2022, Windows).
   Review database and permissions. Run in a new SSMS session.
   Diagnostics only; temporary tables, no user-object changes.
   Capacity ceilings are estimates, not approval to run REBUILD.
   Physical stats OFF by default; enable only one reviewed partition.
*/

-- Run in a new SSMS session; replace the database name.
USE [YourDatabase];
GO
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#RebuildFiles') IS NOT NULL
    DROP TABLE #RebuildFiles;

SELECT df.file_id, fg.name AS FilegroupName,
       df.name AS LogicalFile,
       df.state_desc, fg.is_read_only, fg.is_autogrow_all_files,
       df.is_read_only AS FileReadOnly,
       CONVERT(bigint, df.size) AS SizePages,
       CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages,
       df.max_size AS MaxSizePages,
       df.growth AS GrowthSetting,
       df.is_percent_growth,
       NULLIF(vs.volume_id, N'') AS VolumeId,
       vs.volume_mount_point,
       vs.available_bytes AS VolumeFreeBytes
INTO #RebuildFiles
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0;

SELECT file_id, FilegroupName, LogicalFile, state_desc,
       is_read_only, FileReadOnly, is_autogrow_all_files,
       CAST(SizePages / 131072.0 AS decimal(19,2)) AS SizeGiB,
       CAST(UsedPages / 131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST((SizePages-UsedPages) / 131072.0 AS decimal(19,2)) AS FreeGiB,
       MaxSizePages, GrowthSetting, is_percent_growth,
       VolumeId, volume_mount_point,
       CAST(VolumeFreeBytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM #RebuildFiles
ORDER BY FilegroupName, file_id;

-- Screening budget for ONE target filegroup, not the entire database.
DECLARE @TargetFilegroup sysname = N'PRIMARY';
DECLARE @ReserveGiB decimal(19,2) = 100.0;

IF NOT EXISTS (SELECT 1 FROM #RebuildFiles WHERE FilegroupName = @TargetFilegroup)
    THROW 51001, 'Target filegroup not found.', 1;

;WITH F AS
(
    SELECT VolumeId, volume_mount_point, VolumeFreeBytes,
           (SizePages - UsedPages) / 131072.0 AS InternalFreeGiB,
           CASE
             WHEN GrowthSetting = 0 OR MaxSizePages = 0 THEN 0
             WHEN MaxSizePages = -1 AND SizePages < 2147483647
                THEN (2147483647 - SizePages) / 131072.0
             WHEN MaxSizePages > SizePages
                THEN (CONVERT(bigint, MaxSizePages) - SizePages) / 131072.0
             ELSE 0
           END AS FileGrowthLimitGiB
    FROM #RebuildFiles
    WHERE FilegroupName = @TargetFilegroup
      AND state_desc = 'ONLINE' AND is_read_only = 0 AND FileReadOnly = 0
),
V AS
(
    SELECT VolumeId, MIN(volume_mount_point) AS ExampleMountPoint,
           CASE WHEN COUNT(InternalFreeGiB) = COUNT(*)
                THEN SUM(InternalFreeGiB) END AS InternalFreeGiB,
           SUM(FileGrowthLimitGiB) AS FileGrowthLimitGiB,
           CASE WHEN VolumeId IS NOT NULL
                     AND COUNT(VolumeFreeBytes) = COUNT(*)
                THEN MIN(VolumeFreeBytes) / 1073741824.0 END AS PhysicalFreeGiB
    FROM F
    GROUP BY VolumeId
)
SELECT VolumeId, ExampleMountPoint,
       CAST(InternalFreeGiB AS decimal(19,2)) AS InternalFreeGiB,
       CAST(FileGrowthLimitGiB AS decimal(19,2)) AS FileGrowthLimitGiB,
       CAST(PhysicalFreeGiB AS decimal(19,2)) AS PhysicalFreeGiB,
       CAST(CASE WHEN PhysicalFreeGiB IS NULL THEN NULL
                 WHEN PhysicalFreeGiB <= @ReserveGiB THEN 0
                 WHEN PhysicalFreeGiB - @ReserveGiB < FileGrowthLimitGiB
                   THEN PhysicalFreeGiB - @ReserveGiB
                 ELSE FileGrowthLimitGiB END AS decimal(19,2)) AS GrowthCeilingGiB
FROM V
ORDER BY ExampleMountPoint;

-- Largest enabled rowstore indexes and their allocation types/partitions.
IF OBJECT_ID('tempdb..#RebuildIndexParts') IS NOT NULL
    DROP TABLE #RebuildIndexParts;

SELECT s.name AS SchemaName, t.name AS TableName, i.name AS IndexName,
       i.object_id, i.index_id, i.type_desc, i.fill_factor,
       ps.partition_number, ps.row_count, ds.name AS IndexDataSpace,
       fg.name AS RowstoreFilegroup, lobds.name AS TableLobDataSpace,
       ps.in_row_used_page_count AS InRowPages,
       ps.lob_used_page_count AS LobPages,
       ps.row_overflow_used_page_count AS OverflowPages,
       ps.used_page_count AS UsedPages,
       ps.reserved_page_count AS ReservedPages
INTO #RebuildIndexParts
FROM sys.dm_db_partition_stats AS ps
JOIN sys.indexes AS i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
JOIN sys.tables AS t ON t.object_id = i.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = i.data_space_id
 AND dds.destination_id = ps.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.data_spaces AS lobds ON lobds.data_space_id = t.lob_data_space_id
WHERE i.type IN (1,2) AND i.is_disabled = 0
  AND i.is_hypothetical = 0 AND t.is_ms_shipped = 0;

SELECT TOP (30) SchemaName, TableName, IndexName, type_desc,
       COUNT(*) AS Partitions,
       CAST(SUM(InRowPages)/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(SUM(LobPages)/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(SUM(OverflowPages)/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(SUM(UsedPages)/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(SUM(ReservedPages)/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
GROUP BY SchemaName, TableName, IndexName, type_desc
ORDER BY SUM(UsedPages) DESC;

SELECT TOP (50) SchemaName, TableName, IndexName, partition_number,
       IndexDataSpace, RowstoreFilegroup, TableLobDataSpace, fill_factor,
       CAST(InRowPages/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(LobPages/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(OverflowPages/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(UsedPages/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(ReservedPages/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
ORDER BY UsedPages DESC;

-- Transaction log and resumable operations in the target database.
SELECT name, recovery_model_desc, log_reuse_wait_desc,
       is_accelerated_database_recovery_on
FROM sys.databases WHERE database_id = DB_ID();

SELECT CAST(total_log_size_in_bytes/1073741824.0 AS decimal(19,2)) AS LogSizeGiB,
       CAST(used_log_space_in_bytes/1073741824.0 AS decimal(19,2)) AS LogUsedGiB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;

SELECT total_vlf_count, active_vlf_count, log_truncation_holdup_reason
FROM sys.dm_db_log_stats(DB_ID());

SELECT f.name, f.size/131072.0 AS LogFileGiB,
       f.max_size AS MaxSizePages, f.growth, f.is_percent_growth,
       v.volume_id, v.volume_mount_point,
       v.available_bytes/1073741824.0 AS VolumeFreeGiB
FROM sys.database_files AS f
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) AS v
WHERE f.type = 1;

SELECT OBJECT_SCHEMA_NAME(object_id) AS SchemaName,
       OBJECT_NAME(object_id) AS TableName, name AS IndexName,
       partition_number, state_desc, percent_complete, page_count
FROM sys.index_resumable_operations;

-- Optional physical statistics: OFF by default.
DECLARE @RunPhysicalStats bit = 0;
DECLARE @TargetSchema sysname = N'dbo';
DECLARE @TargetTable sysname = NULL;
DECLARE @TargetIndex sysname = NULL;
DECLARE @PartitionNumber int = 1;
DECLARE @Mode varchar(8) = 'LIMITED';

IF @RunPhysicalStats = 1
BEGIN
    IF @Mode NOT IN ('LIMITED','SAMPLED')
        THROW 51002, 'Use LIMITED or SAMPLED only.', 1;
    DECLARE @ObjectId int = OBJECT_ID(QUOTENAME(@TargetSchema) + N'.'
                                      + QUOTENAME(@TargetTable), 'U');
    DECLARE @IndexId int = (SELECT index_id FROM sys.indexes
        WHERE object_id = @ObjectId AND name = @TargetIndex
          AND type IN (1,2) AND is_disabled = 0 AND is_hypothetical = 0);

    IF @ObjectId IS NULL OR @IndexId IS NULL OR NOT EXISTS
    (
        SELECT 1 FROM sys.partitions
        WHERE object_id = @ObjectId AND index_id = @IndexId
          AND partition_number = @PartitionNumber
    )
        THROW 51003, 'Specify an existing rowstore index and partition.', 1;

    SELECT partition_number, alloc_unit_type_desc, index_level, page_count,
           avg_fragmentation_in_percent, avg_page_space_used_in_percent
    FROM sys.dm_db_index_physical_stats
         (DB_ID(), @ObjectId, @IndexId, @PartitionNumber, @Mode)
    WHERE alloc_unit_type_desc = 'IN_ROW_DATA' AND index_level = 0;
END
ELSE
    PRINT 'Physical scan skipped. Enable only for one reviewed target.';

DROP TABLE #RebuildIndexParts;
DROP TABLE #RebuildFiles;
