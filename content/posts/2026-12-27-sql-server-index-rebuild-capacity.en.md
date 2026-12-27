---
title: "Can We Afford a REBUILD? Index Maintenance in a Multi-Terabyte SQL Server Database"
date: 2026-12-27T21:07:00+01:00
draft: true
translationKey: "sql-server-index-rebuild-capacity"
slug: "sql-server-index-rebuild-capacity-risk"
description: "A DBA case study: evaluate actual filegroup capacity, MAXSIZE, transaction log, and the need for an index rebuild before maintenance."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "DBA", "Indexes", "REBUILD", "Storage", "Performance", "VLDB"]
---

## Can we rebuild the indexes?

In a large SQL Server environment I encountered what initially seems a simple question: can we rebuild indexes in a multi-terabyte database?

There are several data files in one filegroup. Some have very little free space, others can still grow. Free volume space exceeds the permitted growth of the file. The largest indexes occupy terabytes.

I do not start with ALTER INDEX. I start with a capacity budget.

This example is inspired by a real DBA assessment. Names, topology and figures have been replaced with a **fictional teaching model**. It does not disclose production results or measured REBUILD performance. The focus is rowstore on SQL Server 2019/2022 on Windows.

## 1. Three different meanings of free space

| Quantity | Meaning |
|---|---|
| Free pages inside the data file | Space already allocated to the file, available for new allocations |
| Free volume space | Space visible to the operating system, shared by every file on that volume |
| Permitted file growth | Remaining space to MAXSIZE, subject to autogrowth and engine limits |

These quantities are not interchangeable. SQL Server will not automatically use the entire free portion of a volume if a file has reached MAXSIZE or FILEGROWTH is disabled. MAXSIZE=UNLIMITED does not eliminate physical and engine limits either.

Free pages in another filegroup are not automatically available for rebuilding a given index.

## 2. Case study: 9000 GiB of data files

The model has four files in PRIMARY. All figures use GiB (1 GiB = 2³⁰ bytes). The figures below were deliberately changed from the actual case.

| File | Volume | Size GiB | Internal free GiB | Growth to limit GiB |
|---|---|---:|---:|---:|
| A1 | A | 3500 | 0 | 20 |
| A2 | A | 2500 | 100 | 30 |
| B1 | B | 2000 | 100 | 100 |
| B2 | B | 1000 | 200 | UNLIMITED |
| Total | | 9000 | 400 | |

Volume A has 600 GiB free and volume B has 500 GiB. Assume a sample operational reserve of 100 GiB on each volume and that all files have autogrowth enabled.

| Volume | Physical free | After reserve | Theoretical filegroup growth |
|---|---:|---:|---:|
| A | 600 | 500 | min(500, 20 + 30) = 50 |
| B | 500 | 400 | 400 (physical limit) |
| Total | 1100 | 900 | 450 |

The approximate allocation ceiling in this filegroup is **400 + 450 = 850 GiB**. This is not reserved space; it is a static ceiling under the assumptions. It excludes additional internal headroom, concurrent operations, autogrowth increments, storage limits and AUTOGROW_ALL_FILES. If LOG or tempdb shares a volume with data files, they compete for the same reserve. Do not count the 600 GiB separately for A1 and A2.

## 3. Proportional fill: where will new pages go?

SQL Server distributes allocations across files in a filegroup in proportion to available space. A file with substantial headroom can receive a larger share of new allocations. This does not ensure equal I/O distribution or automatically move all existing data.

In the model, the first two files have restricted growth while the last can grow up to system limits. A large rebuild may therefore place a heavy load on a single volume. Before increasing MAXSIZE or adding a file, I check storage policy, actual throughput, latency and the capacity plan. UNLIMITED alone is not a plan.

## 4. Why does REBUILD need space?

A rebuild creates a new structure while the old one still occupies space until the appropriate phase of the operation completes; large deallocations may be deferred until after COMMIT. Depending on the mode, sorting workspace, a temporary mapping index for certain online operations and row versioning may also require space. Online does not mean cost-free or lock-free.

SORT_IN_TEMPDB=ON may move intermediate sort work to tempdb, but it does not move the destination index structure there. If sorting is unnecessary, the option may have no effect. Plan space for both the tempdb and user database transaction logs as well.

New index size depends on FILLFACTOR, compression, data types and distribution, including LOB. UsedGiB is not an exact calculation of extra allocation. It is a screening signal, not a guarantee.

Example indexes (fictional):

| Index | Current UsedGiB | Initial decision given the 850 GiB ceiling |
|---|---:|---|
| IX_A (clustered) | 4500 | Hold full REBUILD |
| IX_B (clustered) | 1500 | Hold full REBUILD |
| IX_C (nonclustered) | 700 | Insufficient headroom; defer and measure |
| IX_D (nonclustered) | 200 | Candidate for further assessment, not automatic approval |

This screening assumes a comparable size for the rebuilt structure. We do not yet know the shares of IN_ROW_DATA, LOB_DATA and ROW_OVERFLOW_DATA, so the table is not a precise calculation of additional GiB.

## 5. Diagnostic script: metadata first

Run the following blocks in order in one dedicated SSMS session after selecting the correct database. They are also available as one SQL file. They run no ALTER INDEX, file changes or DML on user objects. They create local temporary tables only. Appropriate diagnostic permissions are needed, including VIEW SERVER STATE on 2019 or VIEW SERVER PERFORMANCE STATE on 2022 for sys.dm_os_volume_stats, and VIEW DATABASE PERFORMANCE STATE and VIEW SECURITY DEFINITION on 2022 for sys.dm_db_partition_stats. Do not run with a restricted context without verifying result completeness.

### 5.1. Files, filegroups and volumes

```sql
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
```

File sizes are in 8 KiB pages. 131072 pages equal 1 GiB. MaxSizePages=-1 means growth up to engine and storage limits; 0 means no further growth. GrowthSetting=0 disables autogrowth. Percentage-based growth does not have a fixed increment.

### 5.2. Growth budget for one filegroup

```sql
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
```

GrowthCeilingGiB is the lesser of the filegroup files' total potential growth on that volume and the free volume space after subtracting the specified reserve. NULL means a defensible ceiling cannot be calculated. Grouping uses volume identity, not drive letters. A row without a volume identifier needs further verification; it is not treated as one known disk. The sum may still overstate achievable growth due to autogrowth increments, shared thin-provisioned storage or AUTOGROW_ALL_FILES. Set the reserve individually.

### 5.3. Largest indexes and allocation components

```sql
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
```

DMV values are approximate metadata counts. Used and Reserved are different; I separate IN_ROW, LOB and OVERFLOW. Partition breakdown helps assess whether an existing individual partition can be rebuilt rather than the whole index. RowstoreFilegroup shows the index/partition destination; LOB placement may differ and needs additional verification. Do not count the table and clustered index UsedGiB as separate copies of the data.

## 6. LOG and tempdb need their own budgets

Even low current log utilization in SIMPLE does not mean a large operation will fit into the currently allocated log. An active transaction can prevent log reuse, and online REBUILD adds work during concurrent DML. FULL and frequent LOG backups do not guarantee truncation of the active part of the log. Do not change recovery model for maintenance without an approved recovery plan.

Check log size, utilization, growth limits and the reason log space cannot be reused. Check for paused RESUMABLE operations too:

```sql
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
```

Do not sum VolumeFreeGiB across files sharing a volume. In tempdb, separately assess file sizes and free data space (sys.dm_db_file_space_usage), log (sys.dm_db_log_space_usage) and underlying volume headroom. With ADR enabled, check Persistent Version Store costs in the user database as well. With AG or replication, account for transport and redo queues and replication latency.

## 7. Only then measure fragmentation and page density

Does high fragmentation justify REBUILD? Not by itself. I need evidence that index condition affects actual queries. Compare Query Store duration, CPU, logical reads, plans and execution counts. Small, unused or rarely scanned indexes may not need reorganization. Updating statistics could be more appropriate when inaccurate cardinality estimates are the problem.

The optional physical measurement is disabled by default. Enable it for only one verified index and partition:

```sql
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
```

LIMITED can generate noticeable I/O even on one large index and does not return avg_page_space_used_in_percent. SAMPLED estimates page density but may be expensive (for structures below 10,000 pages it scans all pages). Do not run it across an entire multi-terabyte database. In AG, even reading on a secondary can interfere with REDO. Schedule the measurement in a defined window and monitor resource usage.

## 8. REBUILD, REORGANIZE or neither?

| Observation | Decision |
|---|---|
| No measurable performance problem | Do not rebuild just because of fragmentation |
| Plan estimation problem | Consider selectively updating statistics |
| Benefit from better physical page organization and adequate budget | Consider REBUILD of a particular index or partition |
| Need for gradual maintenance and limited headroom | Evaluate REORGANIZE: it needs free space in the file, can generate substantial LOG and does not update statistics |
| Short maintenance window and supported scenario | Consider ONLINE=ON and RESUMABLE=ON; pausing retains both structures and does not eliminate space costs |

Before using ONLINE and RESUMABLE, verify edition and specific index restrictions. RESUMABLE is not compatible with SORT_IN_TEMPDB=ON. Do not automatically set MAXDOP or FILLFACTOR to a magic number; evaluate workload and write patterns first.

## 9. Pre-maintenance checklist

- [ ] Qualify based on queries and measurements, not fragmentation alone.
- [ ] Identify filegroup, partitions, LOB and current allocations.
- [ ] Budget capacity with a reserve for each actual volume.
- [ ] Check LOG, tempdb, ADR, AG/replication and active operations.
- [ ] Verify backup, recovery path and maintenance window.
- [ ] Pilot a representative smaller index and record resource use.
- [ ] Set stop limits: disk reserve, LOG, I/O, blocking, time and HA lag.
- [ ] Measure improvement afterward and update maintenance policy.

For the huge structures in the example, I do not launch a blanket rebuild. I scale work from specific candidates after lab verification and approval of the production conditions.

## Conclusion

Fragmentation is just one signal. For a multi-terabyte database, actual index use, page density, capacity budget and impact on the entire instance can matter more than a simple percentage threshold. A well-designed maintenance process answers two questions: is it necessary, and can it be performed safely?

**The best REBUILD is not the one we launched. It is the one whose cost we can justify with a measurable result.**

## Microsoft documentation

- [Optimize index maintenance](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver16)
- [Disk space requirements for index DDL](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/disk-space-requirements-for-index-ddl-operations)
- [Transaction log disk space for index operations](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/transaction-log-disk-space-for-index-operations)
- [Online index operation guidelines](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/guidelines-for-online-index-operations)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-partition-stats-transact-sql)
- [sys.dm_db_index_physical_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-physical-stats-transact-sql)
- [sys.dm_db_log_space_usage](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-log-space-usage-transact-sql?view=sql-server-ver16)
