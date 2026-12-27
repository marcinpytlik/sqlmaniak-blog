---
title: "Backup History in msdb Hangs: Finding the Cause and Managing Retention Safely"
date: 2026-12-27T22:35:00+01:00
draft: true
translationKey: "sql-server-msdb-backup-history-performance"
slug: "sql-server-msdb-slow-backup-history"
description: "Diagnose slow backup history queries using waits, msdb sizing, correct backupset and backupmediafamily joins, sp_delete_backuphistory and retention."
categories: ["SQL Server"]
tags: ["SQL Server 2022","msdb","Backup","Restore","DBA","Performance","Retention"]
---

## Backups work, but backup history does not respond

Imagine a SQL Server instance hosting dozens of databases. Its FULL, DIFF and LOG jobs follow policy. One day the procedure returning backup history takes a very long time to execute.

Is msdb at fault? Is an index missing? Is there blocking? Or is the application trying to consume hundreds of thousands of rows?

Previously I discussed [why a successful backup does not guarantee a restore](/en/posts/backup-succeeded-can-you-restore-database/). Here the focus is the performance of the history catalog itself and its safe management. The examples target SQL Server 2019/2022; names and numbers are illustrative, not production measurements.

## 1. Is the procedure really hung?

First identify the SPID from the application or Activity Monitor. From another connection substitute its ID for 0 and execute the query several times, comparing samples.

```sql
DECLARE @SessionId int = 0; -- Set the affected session ID.

IF @SessionId <= 0
    THROW 50001, N'Set the affected session ID before running.', 1;

SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       s.session_id, s.status AS SessionStatus,
       s.host_name, s.program_name, s.login_name,
       s.open_transaction_count,
       r.request_id, r.status AS RequestStatus, r.command,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.start_time, r.cpu_time, r.total_elapsed_time,
       r.logical_reads, r.reads, r.writes, r.row_count,
       r.wait_type, r.wait_time, r.wait_resource,
       r.blocking_session_id,
       st.text AS BatchText
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = s.session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE s.session_id = @SessionId;
```

Observe the current wait, blocker, increases in CPU, reads and elapsed time. No active request may mean the client is no longer waiting for the engine or is in a different processing stage. LEFT JOIN preserves an existing session without an active request. SPIDs can be reused, so confirm the session identity.

| Observation | What to check |
|---|---|
| LCK_M_S / LCK_M_* | Head blocker, open transactions, concurrent backup or cleanup |
| PAGEIOLATCH_* | Disk reads, I/O latency, execution plan |
| ASYNC_NETWORK_IO | Returned-row count and result consumption; the network is not always at fault |
| RESOURCE_SEMAPHORE | Memory grant, sorts, cardinality estimates, concurrent load |
| RUNNABLE / increasing CPU | Operator cost and scheduler pressure |
| No active request | Application processing time, timeout and client logs |

One wait sample does not establish a cause. Collect several observations and the complete event sequence. In SQL Server 2022 request diagnostics generally require VIEW SERVER PERFORMANCE STATE; msdb and its DMVs have separate permission requirements. SQL text, accounts and paths can be sensitive; do not publish production output.

## 2. How much space does msdb history really use?

msdb stores backup and restore history, SQL Agent history and other operational data. Total database size does not identify a problematic table.

Instead of starting with expensive COUNT(*) queries across all tables, use partition metadata and check msdb log usage.

```sql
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
```

ApproxRows estimates heap/clustered-index rows without counting the same rows again through nonclustered indexes. Size includes all indexes of the object. MB in the query denotes binary units (MiB). Check data and log file sizes and actual free volume capacity separately.

There is no universal threshold for an oversized msdb. Growth rate, execution plans, available capacity and retention requirements matter.

## 3. Start with backupset, not the whole procedure

If a custom procedure has many joins, begin with a narrow query for one database and the last seven days. Replace ExampleDatabase with the actual name. Collect STATISTICS IO/TIME and the actual execution plan in controlled conditions.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT TOP (100)
       b.backup_set_id, b.database_name,
       b.backup_start_date, b.backup_finish_date,
       b.type, b.is_copy_only,
       b.backup_size, b.compressed_backup_size
FROM msdb.dbo.backupset AS b
WHERE b.database_name = @DatabaseName
  AND b.backup_finish_date >= @Since
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC;

SET STATISTICS TIME OFF;
SET STATISTICS IO OFF;
```

The backup_finish_date range predicate applies no function to the column. The optimizer may use an appropriate existing index, but neither a seek nor a low cost is guaranteed. TOP with deterministic sorting limits output, not necessarily rows read. Return only the columns needed by the consumer.

If this query is fast, analyse the complete procedure's physical plan, estimated and actual rows, sorts, spills to tempdb and differences between parameters. Break down the procedure into testable queries only when safe to execute; do not blindly run data-modifying statements.

## 4. Why can a join to backupmediafamily multiply results?

backupset describes a backup set. backupmediafamily describes the corresponding media families; a striped backup can span multiple devices, and mirrored media sets have additional rows for mirrors.

As an illustrative example, 100 backup sets each written to eight devices without mirroring produce 800 joined rows. Summing backup_size over that result overstates the total backup-set size eightfold. TOP (100) after joining need not represent 100 different backups.

First select 100 backup sets, then show all their media.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

;WITH RecentBackupSets AS
(
    SELECT TOP (100)
           b.backup_set_id, b.media_set_id, b.database_name,
           b.backup_start_date, b.backup_finish_date,
           b.type, b.is_copy_only, b.has_backup_checksums,
           b.backup_size, b.compressed_backup_size,
           b.position
    FROM msdb.dbo.backupset AS b
    WHERE b.database_name = @DatabaseName
      AND b.backup_finish_date >= @Since
    ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC
)
SELECT b.*, m.family_sequence_number, m.mirror, m.physical_device_name
FROM RecentBackupSets AS b
LEFT JOIN msdb.dbo.backupmediafamily AS m
    ON m.media_set_id = b.media_set_id
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC,
         m.mirror, m.family_sequence_number;
```

If the report needs one row per backup, omit device details or aggregate them by media_set_id. LEFT JOIN keeps the backup set even when a matching media entry is unavailable.

physical_device_name is historical information shared by backup and restore operations. It does not prove that the file exists, that the historical path is current, or that the current account has access. Actual recovery requires verification of media, FILE position and the LSN chain.

## 5. Monitoring should return an answer, not the whole history

If the question is when the last FULL, DIFF and LOG backups were taken, details for every device are unnecessary. This example reports the last 30 days:

```sql
DECLARE @Since datetime = DATEADD(day, -30, GETDATE());

SELECT b.database_name,
       MAX(CASE WHEN b.type = 'D' AND b.is_copy_only = 0
                THEN b.backup_finish_date END) AS LastRegularFullInWindow,
       MAX(CASE WHEN b.type = 'I'
                THEN b.backup_finish_date END) AS LastDiffInWindow,
       MAX(CASE WHEN b.type = 'L'
                THEN b.backup_finish_date END) AS LastLogInWindow
FROM msdb.dbo.backupset AS b
WHERE b.backup_finish_date >= @Since
  AND b.type IN ('D', 'I', 'L')
GROUP BY b.database_name
ORDER BY b.database_name;
```

D is a database backup, I a differential database backup, and L a log backup. COPY_ONLY is deliberately excluded from the regular FULL column; a copy-only full backup remains a full backup and can be monitored separately.

NULL means there is no matching entry in the chosen window, not proof that no backup exists. Databases without any matching entries do not appear; a completeness monitor should join the results to the database inventory and account for expected recovery models and backup policies. MAX does not establish the continuity of the LSN chain or achievable RPO. In an AG, history is local to the instance recording the operation; collect data from relevant replicas and backup tools.

## 6. Should we add a custom index to backupset?

Inspect existing indexes and their columns first.

```sql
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
```

Do not immediately create an index based only on a missing-index suggestion. Backupset and backupmediafamily are system database tables used by SQL Server. Changes can affect history writes, maintenance, upgrades and support. Modifications require confirmation of support for the specific version, testing and approval. Usually I prefer narrowing reports, improving queries, applying retention or moving long-term analytics to a reporting database with our own indexes.

Do not use NOLOCK as a universal optimization. Dirty, duplicate or omitted records in a backup report may give a false sense of safety.

## 7. How do we clean up history safely?

The most important rule: **do not issue direct DELETE statements against backupset, backupmediafamily or related tables**. Microsoft provides sp_delete_backuphistory, which handles related backup and restore history. It does not remove physical backup files.

First establish retention based on recovery, audit and organizational needs. If historical data has long-term value, export the agreed scope to a separate repository and validate completeness. Ensure a fresh, verified msdb backup before changing history. The 180 days below are illustrative, not a universal recommendation. Optional counting may scan large tables; perform it at an appropriate time.

```sql
-- Optional estimate. May scan large history tables.
-- Execute independently in a controlled time window.
DECLARE @Cutoff datetime = DATEADD(day, -180, GETDATE());

SELECT @Cutoff AS IllustrativeCutoff,
       COUNT_BIG(*) AS BackupSetsOlderThanCutoff
FROM msdb.dbo.backupset
WHERE backup_finish_date < @Cutoff;

SELECT COUNT_BIG(*) AS RestoreEventsOlderThanCutoff
FROM msdb.dbo.restorehistory
WHERE restore_date < @Cutoff;
```

These counts do not predict the number of all rows deleted or runtime: the procedure also covers backup sets, media and associated restore data.

If years of history have accumulated, plan gradual cleanup using sequentially approved cutoffs, starting with the oldest history and monitoring log usage, blocking and duration. Any individual invocation may still be a large transaction; a calendar interval is not a guaranteed row-count limit. Avoid wrapping a series of calls in one large transaction.

```sql
-- Example only. No deletion executes by default.
-- Confirm retention, archive, verified msdb backup and maintenance window.
-- USE msdb;
-- DECLARE @ApprovedCutoff datetime = '20260101';
-- EXEC dbo.sp_delete_backuphistory @oldest_date = @ApprovedCutoff;
```

The code is intentionally commented out. Once the appropriate cutoff and maintenance window have been approved, the administrator may use the documented procedure or the History Cleanup Task. This is msdb metadata retention, not retention of .bak/.trn files. Physical backups need a separate policy that preserves required restore chains. SQL Agent history cleanup is also a separate task, not a substitute for backup history cleanup.

After cleanup inspect log state and row counts, then repeat query measurements with the same parameters. Do not shrink automatically: free space within a file can be reused. Maintain the defined retention on a regular schedule rather than waiting for the next incident.

## 8. Troubleshooting cheat sheet

| Problem | Next step |
|---|---|
| Procedure appears hung | Check SPID and waits in successive samples |
| High cost even without join | Plan, predicates, statistics, existing indexes |
| Many rows after join | Separate backup_set_id from media families |
| msdb growth | Metadata, log, agreed retention |
| Long-term analytics | Separate reporting database |
| Cleanup required | sp_delete_backuphistory after retention review |
| Latest backup is visible | Verify media and test actual restore |

Slow backup history does not automatically mean msdb is corrupt or needs a new index. Start by determining where time is lost: in the engine, blocking, excessive output, or client processing. Only then change the query, report or retention policy. Remember, backup history is metadata, not a guarantee of recoverability.

## Microsoft Learn documentation

- [Backup history and header information](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/backup-history-and-header-information-sql-server?view=sql-server-ver16)
- [backupset](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupset-transact-sql?view=sql-server-ver16)
- [backupmediafamily](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupmediafamily-transact-sql?view=sql-server-ver16)
- [sp_delete_backuphistory](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-delete-backuphistory-transact-sql?view=sql-server-ver16)
- [System tables](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/system-tables-transact-sql?view=sql-server-ver16)
- [History Cleanup Task](https://learn.microsoft.com/en-us/sql/relational-databases/maintenance-plans/history-cleanup-task-maintenance-plan?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-partition-stats-transact-sql?view=sql-server-ver16)

Examples were reviewed against documentation and statically checked; no live SQL Server execution was performed.
