---
title: "Memory Exception During RESTORE in SSMS: Is SQL Server Really Out of Memory?"
date: 2026-12-27T22:00:00+01:00
draft: true
translationKey: "sql-server-restore-memory-exception"
slug: "sql-server-restore-memory-exception-ssms"
description: "Distinguish an SSMS memory exception from a database engine RESTORE failure using DMVs, ERRORLOG, backup verification, MOVE and buffer sizing."
categories: ["SQL Server"]
tags: ["SQL Server 2022","SSMS","Backup","Restore","Memory","DBA","Troubleshooting"]
---

## SSMS reported OutOfMemoryException. Did the restore fail?

Imagine opening the Restore Database wizard, selecting a .bak file and encountering a memory exception. The first reaction is often to add RAM or change max server memory.

Before doing that, ask: **which process actually reported the error?**

In [The Backup Succeeded. Does That Mean You Can Restore the Database?](/en/posts/backup-succeeded-can-you-restore-database/) I discussed backup verification and recovery testing. Here the focus is diagnosing a specific symptom: a memory exception while working with RESTORE.

The examples target SQL Server 2019/2022 on Windows in a fictional lab. They are not measurements from a production environment.

## 1. Two different layers

SSMS is a client. The destination server's sqlservr.exe process performs the restore. The .bak file is not loaded in its entirety into SSMS or the engine's RAM; SQL Server processes the data stream using I/O buffers and other structures.

| Symptom | Where to investigate |
|---|---|
| System.OutOfMemoryException while selecting a device or expanding a backup list | SSMS process, wizard, metadata, client logs |
| Engine error such as 701 or 802 during actual RESTORE | SQL Server ERRORLOG, server resources and configuration |
| Wizard stops responding | Independent session and operation state first |
| Error 3013 | Preceding messages; usually termination of RESTORE rather than the root cause |

Older SSMS releases used a 32-bit architecture and had limited process address space. This should not be confused with a universal 2 GB limit or a maximum backup size. SSMS 21, released in 2025, is a 64-bit application, as is the newer SSMS line. A larger address space mitigates some problems but cannot eliminate every memory exception. Check Help > About and the full exception text.

## 2. Is RESTORE still running?

Do not start a second restore blindly. Connect to the same instance from another window or client and check:

```sql
SELECT
    SERVERPROPERTY('ServerName') AS InstanceName,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('Edition') AS Edition,
    SYSDATETIMEOFFSET() AS ObservedAt;

SELECT r.session_id, r.command, r.status, r.start_time,
       r.percent_complete,
       CAST(r.estimated_completion_time / 60000.0 AS decimal(19,2)) AS EstimatedMinutesRemaining,
       r.wait_type, r.wait_time, r.blocking_session_id,
       r.total_elapsed_time,
       s.host_name, s.program_name
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = r.session_id
WHERE r.command LIKE N'RESTORE%'
ORDER BY r.start_time;
```

Observe successive samples of percent_complete, wait_type and elapsed time. The estimated remaining minutes can be inaccurate or zero. No row does not establish success or failure: the operation might have completed, never started, or be hidden by current permissions. A client crash or disconnect is not a guarantee that the operation remains active; check the engine.

Also inspect the destination database state, restore history and current ERRORLOG. Replace the fictional name RestoreMemoryLab with the relevant name.

```sql
SELECT name, state_desc, recovery_model_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

SELECT TOP (20)
    rh.restore_date, rh.destination_database_name,
    rh.restore_type, rh.recovery,
    bs.database_name AS SourceDatabase,
    bs.backup_start_date, bs.backup_finish_date
FROM msdb.dbo.restorehistory AS rh
LEFT JOIN msdb.dbo.backupset AS bs
    ON bs.backup_set_id = rh.backup_set_id
WHERE rh.destination_database_name = N'RestoreMemoryLab'
ORDER BY rh.restore_date DESC;

EXEC master.dbo.sp_readerrorlog 0, 1, N'Restore';
EXEC master.dbo.sp_readerrorlog 0, 1, N'Error: 701';
```

Restore history can include earlier operations; correlate timestamps and database state. If log rotation occurred after the error, inspect the appropriate archived ERRORLOG too. These filters are only a starting point: review the complete sequence of messages around the incident. In SQL Server 2022 these DMVs generally require VIEW SERVER PERFORMANCE STATE (VIEW SERVER STATE in older versions); ERRORLOG and msdb have separate permissions. Use an approved diagnostic account.

## 3. If the engine reported the error, measure memory

Check host and SQL Server process memory before the operation, during it if possible, and immediately after the incident:

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       total_physical_memory_kb / 1024.0 AS TotalPhysicalMB,
       available_physical_memory_kb / 1024.0 AS AvailablePhysicalMB,
       available_page_file_kb / 1024.0 AS AvailablePageFileMB,
       system_memory_state_desc
FROM sys.dm_os_sys_memory;

SELECT physical_memory_in_use_kb / 1024.0 AS SqlPhysicalMB,
       virtual_address_space_committed_kb / 1024.0 AS SqlVirtualCommittedMB,
       process_physical_memory_low,
       process_virtual_memory_low
FROM sys.dm_os_process_memory;

SELECT name, value_in_use
FROM sys.configurations
WHERE name IN (N'min server memory (MB)', N'max server memory (MB)');

SELECT TOP (15) type, SUM(pages_kb) / 1024.0 AS AllocatedPagesMB
FROM sys.dm_os_memory_clerks
GROUP BY type
ORDER BY SUM(pages_kb) DESC;
```

One measurement does not establish pressure. The process_physical_memory_low / process_virtual_memory_low flags and the trend in available memory can guide investigation. Memory clerks track allocations attributed to SQL Server; the sum of pages_kb is not the complete process memory footprint.

max server memory is not a limit on all sqlservr.exe allocations. Reserve memory for Windows, other services, backup/restore buffers and other allocations outside that setting. Do not reflexively increase it: that can make pressure worse on a crowded server. Do not clear the plan cache or restart an instance without analysis and an approved maintenance window.

On the client workstation, correlate SSMS Private Bytes and commit with other processes, the error time and the Windows Application/System event logs. Running SSMS as administrator does not change its architecture, add RAM or automatically grant SQL Server's service account access.

## 4. Inspect the backup and plan the destination

If the GUI is the issue, use a plain T-SQL query window or sqlcmd. Do not begin with WITH REPLACE.

The example assumes one standalone full backup, one data/log file pair and backup checksums. The paths, logical names and FILE = 1 are fictional. Determine the real values from metadata.

```sql
RESTORE HEADERONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak';

RESTORE FILELISTONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1;
```

HEADERONLY identifies the backup set's Position, type, timestamps and HasBackupChecksums. FILELISTONLY identifies logical names, original paths and file sizes. With striped backups, supply all required DISK devices, not merely the first file.

Check the SQL Server service account's access to the source file and target directories. A local path refers to the engine's host, not the client workstation. For UNC locations, verify share and NTFS access. Consider the actual sizes of all files reported by FILELISTONLY, free capacity on the destination volumes and growth headroom. A compressed 100 GiB .bak does not imply a 100 GiB restored database.

An older engine cannot restore a backup from a newer engine version. Encrypted backups or TDE may require the corresponding certificate or key with its private key. Access, media reads, file collisions, capacity and encryption failures have their own messages; do not classify them as OOM merely because they occurred in the wizard.

## 5. VERIFYONLY is not a recovery test

For the example with HasBackupChecksums = 1:

```sql
RESTORE VERIFYONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1, CHECKSUM, STOP_ON_ERROR,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf';
```

If the backup does not have checksums, do not force CHECKSUM: perform appropriate verification and plan a test restore. STOP_ON_ERROR stops verification after a detected error. MOVE in VERIFYONLY helps assess planned locations and potential collisions; it does not create database files. VERIFYONLY checks readability and completeness of the backup set and checksums when available, not the complete logical structure of the data.

After verification succeeds, restore to a **new** database in an isolated lab instance. First manually ensure that target files do not exist on the filesystem, paths are correct and each file has its MOVE. The following guards check databases and files registered with the instance, not the filesystem.

```sql
USE master;

IF DB_ID(N'RestoreMemoryLab') IS NOT NULL
    THROW 50001, N'Destination database already exists. Stop.', 1;

IF EXISTS
(
    SELECT 1
    FROM sys.master_files
    WHERE physical_name IN
    (
        N'D:\LabData\RestoreMemoryLab.mdf',
        N'L:\LabLog\RestoreMemoryLab.ldf'
    )
)
    THROW 50002, N'Target file already registered. Stop.', 1;

RESTORE DATABASE [RestoreMemoryLab]
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf',
     CHECKSUM, STOP_ON_ERROR, RECOVERY, STATS = 5;
```

There is no WITH REPLACE; do not overwrite an existing database. RECOVERY is appropriate for a standalone full-backup restore. In a FULL + DIFF + LOG sequence use NORECOVERY at the appropriate stages, followed by RECOVERY at the final step.

With classic sqlcmd and correctly configured Windows authentication, a saved and reviewed script can be run with `sqlcmd -S "LABSQL" -E -b -i "RestoreLab.sql"`. The -b option provides a nonzero exit code when an error occurs; retain complete messages as well. Do not disable TLS certificate verification just to get a connection working.

## 6. BUFFERCOUNT and MAXTRANSFERSIZE: how much memory?

A frequently copied "optimal" configuration uses many buffers and a 4 MiB transfer size. RESTORE documentation gives a simple relationship: nominal buffer space is BUFFERCOUNT × MAXTRANSFERSIZE.

```sql
SELECT
    BufferCount,
    MaxTransferMiB,
    BufferCount * MaxTransferMiB AS NominalBufferMiB
FROM (VALUES (64, 1), (128, 4), (256, 4), (512, 4))
    AS v(BufferCount, MaxTransferMiB);
```

512 × 4 MiB is 2048 MiB for buffers alone. That is not a complete forecast of RAM consumption; other structures and concurrent operations also require memory. Setting the buffer count too high can itself cause an allocation failure.

Do not copy values from a large server without measurements. Start with defaults in controlled conditions, then change one parameter and measure duration, memory, I/O and CPU load. Account for FILESTREAM and In-Memory OLTP requirements: according to the documentation, restore MAXTRANSFERSIZE should be at least as large as at backup time. A bigger transfer does not always improve restore speed.

## 7. Confirm that the incident is resolved

```sql
SELECT name, state_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

-- Run separately on the isolated restored copy:
-- DBCC CHECKDB (N'RestoreMemoryLab') WITH NO_INFOMSGS, ALL_ERRORMSGS;
```

ONLINE is necessary for a standalone recovered copy but does not establish integrity. After recovery run a full DBCC CHECKDB on the isolated copy, check expected data and test application connectivity. Allow for CHECKDB time, I/O and tempdb usage. Record actual restore time, complete messages and validation results, not merely the disappearance of a GUI error.

## 8. Troubleshooting cheat sheet

| Observation | Next step |
|---|---|
| SSMS crashes, independent T-SQL works | Update and diagnose the client; keep the full error |
| Restore is active | Monitor progress; do not duplicate the command |
| Engine reports 701/802 | Capture memory samples, error log and transfer options |
| Cannot read .bak | Check paths, permissions, all devices and media |
| Insufficient space or collision | Plan every MOVE and confirm actual free capacity |
| VERIFYONLY succeeds | Continue full test restore, CHECKDB and application tests |
| 3013 without context | Read the preceding root-cause message |

An SSMS memory exception is not automatically a SQL Server memory shortage, and .bak size is not a RAM requirement. For a DBA, the source of truth is the engine operation, complete messages and proven recovery outcome, not the colour or state of the wizard.

## Microsoft Learn documentation

- [SSMS 21 release notes](https://learn.microsoft.com/en-us/ssms/release-notes-21)
- [Troubleshoot SQL Server backup and restore operation issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/backup-restore/backup-restore-operations)
- [Restore a database to a new location](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/restore-a-database-to-a-new-location-sql-server?view=sql-server-ver16)
- [RESTORE arguments](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-arguments-transact-sql?view=sql-server-ver16)
- [RESTORE VERIFYONLY](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-verifyonly-transact-sql?view=sql-server-ver16)
- [Troubleshoot memory issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/troubleshoot-memory-issues)
- [MSSQLSERVER_701](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-701-database-engine-error?view=sql-server-ver16)
- [Server memory configuration](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/server-memory-server-configuration-options?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)

Examples were reviewed against documentation; they were not run on a live SQL Server instance.
