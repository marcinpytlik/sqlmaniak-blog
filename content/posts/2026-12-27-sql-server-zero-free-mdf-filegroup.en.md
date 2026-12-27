---
title: "0 MB Free in an MDF or NDF File – Where Are We Actually Running Out of Space?"
date: 2026-12-27T21:25:00+01:00
draft: true
translationKey: "sql-server-zero-free-mdf-filegroup"
slug: "sql-server-0-mb-free-filegroup"
description: "Diagnose a SQL Server 0 MB free data-file alert, map partitions and allocation units to filegroups, distinguish errors 1101/1105, and manage autogrowth."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "DBA", "MDF", "NDF", "Filegroup", "Autogrowth", "Partitioning"]
---

## The disk has free space, but the data file reports 0 MB

During a DBA assessment, I encountered an alert reporting zero free space inside a data file. The first question was whether SQL Server had just run out of space to write.

The operating system turned out to report considerable physical headroom. The database had several filegroups, some of which were nearly full. Its autogrowth settings used very small increments.

I previously covered [why a file may fail to grow even when autogrowth is enabled](/en/posts/autogrowth-wlaczony-plik-bazy-nie-rozszerza-sql-server/). Here I focus on a different question: **which filegroup will receive the next allocation, and could that allocation fail even though the disk has free space?**

The examples concern SQL Server 2019/2022 on Windows. The figures, names and sizes below are a fictional teaching model inspired by a real assessment, not a disclosure of the production configuration.

## 1. Do not confuse the file, filegroup and volume

MDF and NDF are data files; LDF stores the transaction log. Physical file size does not tell us how many pages have been allocated. Free space inside a file is not the same as free space on the volume. Moreover, free pages in another filegroup are not automatically available to an index or partition that allocates space in a particular group.

Example of three filegroups on the same volume:

| Filegroup / file | Size GiB | Internal free GiB | Autogrowth |
|---|---:|---:|---|
| PRIMARY / LabPrimary | 120 | 20 | 1 MiB |
| FG_HOT / LabHot | 200 | 0 | 64 MiB |
| FG_ARCHIVE / LabArchive | 160 | 0.1 | 100 MiB |

The volume has 700 GiB free and LabHot has MAXSIZE 240 GiB. All filegroups in the example are writable.

If current inserts go to FG_HOT, the 20 GiB in PRIMARY does not solve the problem. LabHot can still grow, but it has 40 GiB remaining to its configured limit, and further allocations may depend on successful autogrowth. The 0 MiB reading itself does not prove a write failure has occurred.

## 2. Step one: check the exact file state

First identify the database and file reported by the alert. Read FILEPROPERTY(name,'SpaceUsed') in the correct database context, for ordinary ROWS data files only. Diagnostic queries are read-only and require appropriate metadata visibility. sys.dm_os_volume_stats requires VIEW SERVER STATE on SQL Server 2019 or VIEW SERVER PERFORMANCE STATE on SQL Server 2022.

```sql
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
```

A page is 8 KiB; 128 pages equal 1 MiB. FreePages distinguishes a genuine zero from rounding in a monitoring dashboard. NULL does not mean zero; it means that the measurement cannot be interpreted. Free pages are also different from unused bytes within already allocated pages.

VolumeFreeGiB describes the entire volume, not a private reserve for the individual file. When several files have the same volume_id, do not add this quantity repeatedly. MAXSIZE=-1 is not infinite growth: there are engine and storage limits.

## 3. Step two: which filegroup actually has a problem?

One file's result is insufficient to evaluate the entire group.

```sql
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
```

FreeMiB sums free pages in all ordinary data files in the group. OnlineWritableFreeMiB narrows the view to online files in a writable group. If an important measurement is unknown, it is not replaced with zero. No online writable files is a separate condition to investigate.

If other files within the same group can accept an allocation, a single full NDF does not necessarily mean the entire filegroup is full. Proportional fill distributes allocations according to free space within the files of that group. It does not redirect allocations to another filegroup. is_autogrow_all_files indicates whether the group is configured to grow all files together, which matters for required volume space.

Nor do I assume that a group named FG_ARCHIVE is read-only. Its actual state and how the application uses archived data determine that.

## 4. Step three: which filegroup receives the partition?

For nonpartitioned rowstore, data_space_id points to a filegroup. For a partitioned index it identifies the partition scheme. Consequently, a simple JOIN from sys.indexes to sys.filegroups can miss partitioned objects.

The query maps rowstore indexes and heaps to their partitions' destination filegroups. It also shows the partition function and range boundaries.

```sql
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
```

With RANGE RIGHT, the lower boundary belongs to that partition and the upper belongs to the next; with RANGE LEFT the reverse applies. Account for the outermost partitions and any actual NULL boundary values. Use the partition key value and actual boundaries to determine where the write should land. Each index can have a different placement.

### Actual allocation, not just planned placement

A partition scheme alone does not fully explain occupancy. LOB data may be placed separately. For the selected group, I therefore examine actual allocation units using sys.allocation_units.data_space_id. Set @Filegroup to the group named in the alert.

```sql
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
```

The hobt_id join applies to IN_ROW_DATA and ROW_OVERFLOW_DATA, and partition_id to LOB_DATA. This lists the largest rowstore allocations in the selected filegroup, not the distribution of pages among individual files. It does not cover columnstore, FILESTREAM or every engine-internal object, so the sum of the results need not equal total occupied space in the group. Deferred deallocation after large DDL operations may also affect the picture.

## 5. Step four: an alert or an actual failure?

| Symptom | Interpretation |
|---|---|
| FreePages = 0, but the file can grow | Evaluate autogrowth risk and duration; not proof of failure |
| The filegroup lacks space for the required allocation | The write or operation may fail |
| 1101 or 1105 | Failed page or space allocation in a particular filegroup; read the message |
| 9002 | Transaction log problem; different diagnosis |

I check the SQL Server error log, application logs and the time window of the alert. Where needed, repeat the search in archived ERRORLOG files by changing the first sp_readerrorlog argument. Check file growth events in monitoring or Extended Events too. The absence of an entry in the current ERRORLOG does not establish that no problem occurred.

```sql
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
```

Reading the error log requires appropriate permissions, VIEW ANY ERROR LOG on SQL Server 2022. For a log problem, analyze log_reuse_wait_desc and active transactions rather than using FILEPROPERTY for LDF.

## 6. Step five: remove an unsafe dependence on autogrowth

If the target group is writable, storage and MAXSIZE permit controlled expansion, and the approved capacity plan includes that space, consider pre-growing the file. I do not want ordinary writes to routinely trigger growth on the application's critical path.

In this fictional model, increasing LabHot from 200 to 210 GiB stays below the 240 GiB MAXSIZE. A 1 GiB increment is an example to test, not a universal recommendation. The following command is deliberately commented out so the diagnostic script makes no changes.

```sql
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
```

SIZE is the **new total size**, not the amount of additional space. FILEGROWTH controls the next automatic increment. SQL Server's MB unit in this context corresponds to MiB. Changing MAXSIZE, adding a file to the target filegroup, or expanding storage requires separate approval.

Small growth, such as 1 MiB for a large and steadily growing file, can increase the frequency of expansion and raise latency. Extremely large growth may take too long or exceed available space. Choose the increment from observed growth rates, growth duration and reserve. Instant File Initialization can help data file growth, but TDE prevents that optimization for data files, for example; the log has different rules (SQL Server 2022 supports IFI for log autogrowth events up to 64 MB). Do not assume IFI alone solves the issue.

I do not run SHRINK in response to zero free pages. Shrinking a file does not create new free space inside the filegroup. Do not delete MDF/NDF/LDF files at the operating-system level or make an archive group READ_ONLY without understanding its dependencies.

## 7. What should a useful alert look like?

For each writable filegroup, monitor separately:

- Free pages and the rate at which they are being consumed.
- Growth potential under current MAXSIZE and FILEGROWTH, file state and group growth settings.
- Free space per actual volume and the count and duration of autogrowth events.
- Errors 1101/1105 and potential application impact.
- Estimated time until capacity is exhausted based on observed growth.

If new data goes to FG_HOT and FG_ARCHIVE is intended to be static, set different alert thresholds. Do not blindly silence archive alerts, though: first check if late inserts, jobs or other indexes continue allocating pages there.

## Conclusion

A "0 MB free space" alert should trigger diagnosis, not automatic SHRINK or changes to all files. Check the exact page count, correct filegroup, actual allocations and ability to grow. This complements REBUILD capacity planning: understand the cause of the alert first, then evaluate the budget for larger operations.

**Free disk space is not the same as space available for the next SQL Server write.**

## Microsoft documentation

- [MSSQLSERVER_1101](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1101-database-engine-error)
- [MSSQLSERVER_1105](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1105-database-engine-error?view=sql-server-ver16)
- [FILEPROPERTY](https://learn.microsoft.com/en-us/sql/t-sql/functions/fileproperty-transact-sql?view=sql-server-ver16)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.allocation_units](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-allocation-units-transact-sql?view=sql-server-ver16)
- [Configure autogrow and autoshrink](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/database-file-operations/considerations-autogrow-autoshrink)
- [Instant file initialization](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-instant-file-initialization?view=sql-server-ver16)
- [sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)
