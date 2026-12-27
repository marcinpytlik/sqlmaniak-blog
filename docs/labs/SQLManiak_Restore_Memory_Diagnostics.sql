-- SQLManiak: RESTORE memory exception diagnostic runbook
-- SQL Server 2019/2022, Windows. Use an authorized diagnostic account.
-- Diagnostic queries only by default. Names and paths are fictional.
-- Replace the database filter after identifying the affected database.
-- Optional backup verification and RESTORE examples are disabled.
-- Run those separately ONLY in an isolated lab after reviewing every path,
-- checking backup metadata, destination capacity, and physical file absence.

-- Section 1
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

-- Section 2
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

-- Section 3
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

-- Section 4
-- RESTORE HEADERONLY
-- FROM DISK = N'X:\LabBackup\ExampleFull.bak';
-- 
-- RESTORE FILELISTONLY
-- FROM DISK = N'X:\LabBackup\ExampleFull.bak'
-- WITH FILE = 1;

-- Section 5
-- RESTORE VERIFYONLY
-- FROM DISK = N'X:\LabBackup\ExampleFull.bak'
-- WITH FILE = 1, CHECKSUM, STOP_ON_ERROR,
--      MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
--      MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf';

-- Section 6
-- USE master;
-- 
-- IF DB_ID(N'RestoreMemoryLab') IS NOT NULL
--     THROW 50001, N'Destination database already exists. Stop.', 1;
-- 
-- IF EXISTS
-- (
--     SELECT 1
--     FROM sys.master_files
--     WHERE physical_name IN
--     (
--         N'D:\LabData\RestoreMemoryLab.mdf',
--         N'L:\LabLog\RestoreMemoryLab.ldf'
--     )
-- )
--     THROW 50002, N'Target file already registered. Stop.', 1;
-- 
-- RESTORE DATABASE [RestoreMemoryLab]
-- FROM DISK = N'X:\LabBackup\ExampleFull.bak'
-- WITH FILE = 1,
--      MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
--      MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf',
--      CHECKSUM, STOP_ON_ERROR, RECOVERY, STATS = 5;

-- Section 7
SELECT
    BufferCount,
    MaxTransferMiB,
    BufferCount * MaxTransferMiB AS NominalBufferMiB
FROM (VALUES (64, 1), (128, 4), (256, 4), (512, 4))
    AS v(BufferCount, MaxTransferMiB);

-- Section 8
SELECT name, state_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

-- Run separately on the isolated restored copy:
-- DBCC CHECKDB (N'RestoreMemoryLab') WITH NO_INFOMSGS, ALL_ERRORMSGS;
