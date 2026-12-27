/* SQLManiak - filegroup allocation diagnostics (SQL Server 2019/2022, Windows).
   Review database name and @Filegroup, permissions and metadata visibility.
   Read only; the illustrative ALTER DATABASE statement is commented out.
*/

-- Run in the affected user database, not in master.
USE [YourDatabase];
GO

SELECT DB_NAME() AS DatabaseName,
       df.file_id, df.name AS LogicalFile,
       fg.name AS FilegroupName, df.state_desc,
       df.size AS SizePages, u.UsedPages,
       CONVERT(bigint, df.size) - u.UsedPages AS FreePages,
       CAST(df.size / 128.0 AS decimal(19,3)) AS SizeMiB,
       CAST((CONVERT(bigint, df.size) - u.UsedPages) / 128.0
            AS decimal(19,3)) AS FreeMiB,
       df.max_size AS MaxSizePages,
       CASE
         WHEN df.max_size = -1 THEN 'UNLIMITED'
         WHEN df.max_size = 0 THEN 'NO_GROWTH'
         ELSE CONVERT(varchar(40),
                      CAST(df.max_size / 128.0 AS decimal(19,2))) + ' MiB'
       END AS ConfiguredMax,
       CASE
         WHEN df.growth = 0 THEN 'DISABLED'
         WHEN df.is_percent_growth = 1 THEN CONCAT(df.growth, '%')
         ELSE CONCAT(CAST(df.growth / 128.0 AS decimal(19,2)), ' MiB')
       END AS GrowthSetting,
       vs.volume_id, vs.volume_mount_point,
       CAST(vs.available_bytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
CROSS APPLY (VALUES (CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed'))))
    AS u(UsedPages)
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0
ORDER BY fg.name, df.file_id;

-- ROWS filegroup summary; unknown measurements remain NULL.
;WITH F AS
(
    SELECT df.data_space_id, df.state, df.is_read_only,
           df.size AS SizePages,
           CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages
    FROM sys.database_files AS df
    WHERE df.type = 0
)
SELECT fg.name AS FilegroupName, fg.is_default,
       fg.is_read_only, fg.is_autogrow_all_files,
       COUNT(*) AS DataFileCount,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0 THEN 1 ELSE 0 END)
           AS OnlineWritableFiles,
       CAST(SUM(CONVERT(bigint, F.SizePages))/128.0 AS decimal(19,3)) AS SizeMiB,
       CASE WHEN COUNT(F.UsedPages) = COUNT(*)
            THEN CAST(SUM(CONVERT(bigint,F.SizePages)-F.UsedPages)/128.0
                 AS decimal(19,3)) END AS FreeMiB,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                AND F.UsedPages IS NULL THEN 1 ELSE 0 END) AS UnknownWritableFiles,
       CASE WHEN SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               AND F.UsedPages IS NULL THEN 1 ELSE 0 END) = 0
                  AND fg.is_read_only = 0
            THEN CAST(SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               THEN CONVERT(bigint,F.SizePages)-F.UsedPages
                               ELSE 0 END)/128.0 AS decimal(19,3))
       END AS OnlineWritableFreeMiB
FROM F
JOIN sys.filegroups AS fg ON fg.data_space_id = F.data_space_id
GROUP BY fg.name, fg.is_default, fg.is_read_only, fg.is_autogrow_all_files
ORDER BY fg.name;

-- Logical rowstore partition destination (heap or B-tree).
SELECT s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, ds.name AS IndexDataSpace,
       sch.name AS PartitionScheme,
       pf.name AS PartitionFunction,
       pf.boundary_value_on_right AS IsRangeRight,
       lo.value AS LowerBoundary,
       hi.value AS UpperBoundary,
       fg.name AS RowstoreFilegroup
FROM sys.tables AS t
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.indexes AS i ON i.object_id = t.object_id
JOIN sys.partitions AS p
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.partition_schemes AS sch ON sch.data_space_id = i.data_space_id
LEFT JOIN sys.partition_functions AS pf ON pf.function_id = sch.function_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = sch.data_space_id
 AND dds.destination_id = p.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.partition_range_values AS lo
  ON lo.function_id = pf.function_id AND lo.boundary_id = p.partition_number - 1
LEFT JOIN sys.partition_range_values AS hi
  ON hi.function_id = pf.function_id AND hi.boundary_id = p.partition_number
WHERE t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND i.is_disabled = 0 AND i.is_hypothetical = 0
ORDER BY s.name, t.name, i.index_id, p.partition_number;

-- Actual rowstore allocations aggregated by allocation-unit filegroup.
DECLARE @Filegroup sysname = N'FG_HOT'; -- Replace with the alerted filegroup.
IF NOT EXISTS (SELECT 1 FROM sys.filegroups WHERE name = @Filegroup)
    THROW 51001, 'Filegroup not found in current database.', 1;

SELECT TOP (50) fg.name AS AllocationFilegroup,
       s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, au.type_desc AS AllocationType,
       CAST(SUM(au.total_pages)/128.0 AS decimal(19,2)) AS ReservedMiB,
       CAST(SUM(au.used_pages)/128.0 AS decimal(19,2)) AS UsedMiB
FROM sys.allocation_units AS au
JOIN sys.partitions AS p
  ON (au.type IN (1,3) AND au.container_id = p.hobt_id)
  OR (au.type = 2 AND au.container_id = p.partition_id)
JOIN sys.indexes AS i
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.tables AS t ON t.object_id = p.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.filegroups AS fg ON fg.data_space_id = au.data_space_id
WHERE fg.name = @Filegroup
  AND t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND au.type IN (1,2,3) AND i.is_hypothetical = 0
GROUP BY fg.name, s.name, t.name, i.name, p.partition_number, au.type_desc
ORDER BY SUM(au.total_pages) DESC;

-- Error log searches, current SQL Server log only.
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1101';
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1105';
EXEC master.sys.sp_readerrorlog 0, 1, N'Autogrow';

-- Transaction log is a different problem.
SELECT d.recovery_model_desc, d.log_reuse_wait_desc,
       CAST(l.total_log_size_in_bytes/1048576.0 AS decimal(19,2)) AS LogSizeMiB,
       CAST(l.used_log_space_in_bytes/1048576.0 AS decimal(19,2)) AS LogUsedMiB,
       l.used_log_space_in_percent
FROM sys.databases AS d
CROSS JOIN sys.dm_db_log_space_usage AS l
WHERE d.database_id = DB_ID();

/*
 FICTIONAL LAB EXAMPLE ONLY - no change is executed.
 Current LabHot: 200 GiB, configured MAXSIZE: 240 GiB.
 Planned size: 210 GiB = 215040 MiB. Growth: 1 GiB.
 Recheck all limits, volumes, backup and maintenance approval first.

ALTER DATABASE [LabCapacity]
MODIFY FILE
(
    NAME = N'LabHot',
    SIZE = 215040MB,
    FILEGROWTH = 1024MB
);
*/
