---
title: "Who Is Blocking a Table in SQL Server? From Lock to Head Blocker"
date: 2026-12-27T22:22:00+01:00
draft: true
translationKey: "sql-server-find-table-head-blocker"
slug: "sql-server-find-table-head-blocker"
description: "Blocking diagnostics using DMVs: session chains, sleeping head blockers, open transactions and correct OBJECT, KEY, PAGE and RID resource mapping."
categories: ["SQL Server"]
tags: ["SQL Server 2022","Blocking","Locks","Head blocker","DBA","T-SQL"]
---

## Who has locked my table?

This is one of the most common questions a DBA receives. Usually the first step is to get the SPID from blocking_session_id. But does that number really identify the cause of the incident?

In [Blocking, Lock Waits, and Timeouts](/en/posts/blocking-lock-waits-timeouts/) I discussed correlating these three phenomena. Here we go further: from a specific table, index and resource to the underlying session and open transaction.

The examples target SQL Server 2019/2022 and rowstore tables. Diagnostic queries are read-only apart from a local temporary table. Run the demonstration only in a new, empty lab database, never in production.

## 1. Who is waiting for whom?

First examine relationships across the instance, not only in the selected database. A session can hold locks in several databases.

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       r.session_id AS WaitingSessionId,
       r.request_id,
       r.blocking_session_id AS BlockingSessionId,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.wait_type, r.wait_time AS WaitMs, r.wait_resource,
       ws.login_name AS WaitingLogin,
       ws.host_name AS WaitingHost,
       bs.login_name AS BlockingLogin,
       bs.host_name AS BlockingHost,
       bs.program_name AS BlockingProgram,
       bs.status AS BlockingSessionStatus,
       bs.open_transaction_count AS BlockingOpenTransactions,
       wt.text AS WaitingBatch
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS ws
    ON ws.session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions AS bs
    ON bs.session_id = r.blocking_session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS wt
WHERE r.blocking_session_id <> 0
ORDER BY r.wait_time DESC, r.session_id;
```

This is a snapshot of current requests. The LEFT JOIN to sys.dm_exec_sessions preserves cases where no corresponding active session exists; the blocker need not have an active request. WaitingBatch contains the batch text, not necessarily the exact current statement. RequestDatabase describes request context, not necessarily the database of the locked resource.

| blocking_session_id | Interpretation |
|---|---|
| 0 / NULL | No identified blocker |
| > 0 | Session identifier |
| -2 | Orphaned distributed transaction |
| -3 | Deferred recovery transaction |
| -4 | Latch owner temporarily undetermined |
| -5 | Owner of this latch type is not tracked |

Negative values are not user SPIDs. Not every wait is a table lock. LCK_M_* waits involve locks; a latch is a different synchronization mechanism. Absence of a positive SPID does not rule out a problem.

In SQL Server 2022 these DMVs generally require VIEW SERVER PERFORMANCE STATE (VIEW SERVER STATE in older versions); metadata and text visibility may be restricted further. Results can contain sensitive logins, host names and SQL text. Store them securely.

## 2. Blocking tree: session 71 may not be the cause

Fictional example: 74 waits for 71, which waits for 65. Terminating 71 does not solve the problem with 65. First capture the session relationships in #temp and find positive root candidates: blocking sessions that are not themselves waiting on an identified resource.

```sql
DROP TABLE IF EXISTS #SqlManiakBlockingEdges;

SELECT DISTINCT
       CONVERT(int, session_id) AS Waiter,
       CONVERT(int, blocking_session_id) AS Blocker
INTO #SqlManiakBlockingEdges
FROM sys.dm_exec_requests
WHERE blocking_session_id <> 0
  AND session_id <> blocking_session_id;

;WITH Roots AS
(
    SELECT DISTINCT e.Blocker AS RootSessionId
    FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker > 0
      AND NOT EXISTS
      (
          SELECT 1 FROM #SqlManiakBlockingEdges AS x
          WHERE x.Waiter = e.Blocker
      )
),
Tree AS
(
    SELECT RootSessionId, RootSessionId AS SessionId,
           CAST(0 AS int) AS Depth,
           CAST('/' + CONVERT(varchar(12), RootSessionId) + '/'
                AS varchar(8000)) AS SessionPath
    FROM Roots
    UNION ALL
    SELECT t.RootSessionId, e.Waiter, t.Depth + 1,
           CAST(t.SessionPath + CONVERT(varchar(12), e.Waiter) + '/'
                AS varchar(8000))
    FROM Tree AS t
    JOIN #SqlManiakBlockingEdges AS e ON e.Blocker = t.SessionId
    WHERE t.Depth < 32
      AND CHARINDEX('/' + CONVERT(varchar(12), e.Waiter) + '/',
                    t.SessionPath) = 0
)
SELECT t.RootSessionId, t.SessionId, t.Depth, t.SessionPath,
       s.status, s.login_name, s.host_name, s.program_name,
       s.open_transaction_count
FROM Tree AS t
LEFT JOIN sys.dm_exec_sessions AS s ON s.session_id = t.SessionId
ORDER BY t.RootSessionId, t.SessionPath
OPTION (MAXRECURSION 100);
```

Depth = 0 identifies a candidate head blocker. Other levels show directly or indirectly blocked sessions. A depth limit of 32 and path checking prevent unlimited expansion of loops. This is a session-level snapshot, so MARS and parallelism can introduce multiple relationships. A chain with no root (for example a cycle or negative identifier) requires examination of the original edges and individual task waits. This is not an atomic snapshot of all DMVs or a deadlock detector.

## 3. Sleeping, yet still blocking

This case matters. A client performs an UPDATE within a transaction, then becomes idle without COMMIT or ROLLBACK. The session may not appear in dm_exec_requests even though it holds locks. In the same diagnostic session, after creating #SqlManiakBlockingEdges, check:

```sql
SELECT s.session_id, s.status, s.is_user_process,
       s.login_name, s.host_name, s.program_name,
       s.login_time, s.last_request_start_time, s.last_request_end_time,
       s.open_transaction_count,
       ib.event_info AS LastSubmittedInput
FROM sys.dm_exec_sessions AS s
OUTER APPLY sys.dm_exec_input_buffer(s.session_id, NULL) AS ib
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = s.session_id
)
ORDER BY s.open_transaction_count DESC, s.session_id;

SELECT st.session_id, atr.transaction_id, atr.name,
       atr.transaction_begin_time, atr.transaction_state,
       DB_NAME(dt.database_id) AS TransactionDatabase,
       dt.database_transaction_log_bytes_used,
       dt.database_transaction_log_bytes_reserved
FROM sys.dm_tran_session_transactions AS st
JOIN sys.dm_tran_active_transactions AS atr
    ON atr.transaction_id = st.transaction_id
LEFT JOIN sys.dm_tran_database_transactions AS dt
    ON dt.transaction_id = atr.transaction_id
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = st.session_id
)
ORDER BY atr.transaction_begin_time, st.session_id;
```

LastSubmittedInput may not be the statement that originally acquired the lock. It is the last available input buffer, not the complete history of transaction statements. Identify session_id, login_time, account, application, transaction identifier and age, and log usage per database. Logged bytes are an indicator of the amount of work, not an accurate rollback-time estimate. One transaction can be associated with multiple sessions, and a session with multiple transactions.

After any delay, recheck login_time and current state because SPIDs can be reused.

## 4. Correctly map locks to a table

Many scripts attempt OBJECT_NAME(resource_associated_entity_id) regardless of resource type. That is wrong. Parsing wait_resource or resource_description is not a universal mapping method either. The resource_database_id and resource_description columns belong to dm_tran_locks, not dm_exec_requests.

| resource_type | Meaning of resource_associated_entity_id |
|---|---|
| OBJECT | object_id in resource_database_id |
| KEY | hobt_id from sys.partitions |
| PAGE / RID | hobt_id, when available |
| HOBT / OIB | hobt_id |
| ALLOCATION_UNIT | allocation_unit_id from sys.allocation_units |

KEY identifies an index or partition structure (HoBt), not a table ID. ALLOCATION_UNIT requires separate allocation-unit mapping, and mechanisms such as columnstore or newer optimized locking have other rules.

Select the database containing the table. Replace dbo.BlockingLab with the relevant object and run the script. Matching lock_owner_address correlates an observed task wait with a lock request; it does not replace the blocker relationship or full resource analysis.

```sql
DECLARE @TargetObjectId int = OBJECT_ID(N'dbo.BlockingLab', N'U');

IF @TargetObjectId IS NULL
    THROW 50001, N'Table not found or metadata not visible in current database.', 1;

SELECT DB_NAME(l.resource_database_id) AS ResourceDatabase,
       OBJECT_SCHEMA_NAME(@TargetObjectId) AS SchemaName,
       OBJECT_NAME(@TargetObjectId) AS TableName,
       i.name AS IndexName, p.index_id, p.partition_number,
       l.resource_type, l.resource_subtype,
       l.resource_associated_entity_id, l.resource_description,
       l.request_session_id, l.request_mode, l.request_status,
       l.request_owner_type, l.request_owner_id,
       w.blocking_session_id AS ObservedTaskBlocker,
       w.wait_duration_ms AS TaskWaitMs, w.wait_type AS TaskWaitType
FROM sys.dm_tran_locks AS l
LEFT JOIN sys.partitions AS p
    ON l.resource_database_id = DB_ID()
   AND l.resource_type IN (N'KEY', N'PAGE', N'RID', N'HOBT', N'OIB')
   AND l.resource_associated_entity_id = p.hobt_id
LEFT JOIN sys.indexes AS i
    ON i.object_id = p.object_id
   AND i.index_id = p.index_id
LEFT JOIN sys.dm_os_waiting_tasks AS w
    ON w.resource_address = l.lock_owner_address
   AND w.session_id = l.request_session_id
WHERE l.resource_database_id = DB_ID()
  AND
  (
      (l.resource_type = N'OBJECT'
       AND l.resource_associated_entity_id = @TargetObjectId)
      OR p.object_id = @TargetObjectId
  )
ORDER BY l.request_session_id, l.request_status, l.resource_type;
```

Not every GRANTED lock causes blocking. S, X, U, IX, IS and schema locks have different compatibility rules. WAIT means waiting for a grant, CONVERT means waiting to change an already granted lock mode. Low-priority statuses also exist. Multiple locks on one object may refer to different resources. Full resource matching requires equality of the resource's identifying attributes within its database.

The query deliberately does not resolve every resource type and does not guess table ownership when HoBt is unavailable. Investigate such PAGE/RID resources separately:

```sql
SELECT TOP (100)
       request_session_id, resource_type,
       resource_description, resource_associated_entity_id,
       request_mode, request_status
FROM sys.dm_tran_locks
WHERE resource_database_id = DB_ID()
  AND resource_type IN (N'PAGE', N'RID')
  AND COALESCE(resource_associated_entity_id, 0) = 0
ORDER BY request_session_id, resource_type;
```

Further analysis may require identifying file_id and page_id and validating page metadata, for example with sys.dm_db_page_info on SQL Server 2019+. Do not assign these locks to a particular table based on zero alone. Lack of a mapping result does not prove absence of blocking.

## 5. Lab: a head blocker without an active request

Create an empty lab database and select it in three separate SSMS connections (A, B and C). In one, create the table once:

```sql
CREATE TABLE dbo.BlockingLab
(
    Id int NOT NULL PRIMARY KEY CLUSTERED,
    CounterValue int NOT NULL
);
INSERT INTO dbo.BlockingLab (Id, CounterValue)
VALUES (1, 0), (2, 0);
```

In fresh connection A:

```sql
-- Session A: fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50002, N'Use a fresh connection with no transaction.', 1;

BEGIN TRANSACTION;
UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 1 WHERE Id = 1;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
-- Leave the transaction open briefly for the lab. Do not disconnect.
```

After the batch finishes, A still has an open transaction. Now in fresh connection B:

```sql
-- Session B: another fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50003, N'Use a fresh connection with no transaction.', 1;

SET LOCK_TIMEOUT 60000;

BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 10 WHERE Id = 1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

SET LOCK_TIMEOUT -1;
```

The second UPDATE should wait for the resource modified by A. UPDATE on both sides illustrates a write/write conflict even with RCSI enabled. B times out after 60 seconds and rolls back its own transaction regardless of the result; error 1222 is expected after a lock timeout.

While B is waiting, execute sections 1–4 in order using connection C. Expected observations: B names A as blocker, A may be sleeping and has an open transaction; the tree identifies A as root and the table shows locks, with exact granularity and modes depending on the plan and engine. These are expected results, not measurements from a running instance.

After observing, return to the same connection A and roll back its transaction:

```sql
-- Session A only, on the same connection used for the lab:
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
```

Confirm B completed and rerun diagnostics. If the lab is interrupted, ensure both sessions' transactions are ended; do not leave them open.

## 6. Should we automatically KILL the blocker?

No. First collect evidence, assess the number and age of blocked requests, open transactions and business impact. Prefer having the application and its owner properly conclude the transaction.

KILL is a last-resort, explicitly approved action. System sessions and negative identifiers must not be handled like ordinary user SPIDs. Before intervening, verify the session has not changed (login_time, host, program, transaction). Undo may take time and continue holding locks; observe a rollback already in progress using KILL <session_id> WITH STATUSONLY. Do not blindly repeat ordinary KILL. Do not substitute NOLOCK just to eliminate an alert: it may return incorrect data.

## 7. From snapshot to history

DMVs show current state. For recurring incidents, use lightweight periodic samples, correlate application timeouts and use Extended Events (blocked_process_report after deliberately configuring blocked process threshold). Reports are not generated for every wait type. A deadlock is a dependency cycle resolved by the engine choosing a victim; use xml_deadlock_report for evidence, not the snapshot tree alone.

**The key point:** the blocker ID is the beginning of diagnosis, not its conclusion. Combining wait relationships, correct resource mapping and transaction information takes us from "the table is blocked" to an actionable cause.

## Microsoft Learn documentation

- [Understand and resolve blocking](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_locks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-locks-transact-sql?view=sql-server-ver16)
- [sys.dm_exec_input_buffer](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-input-buffer-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_session_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-session-transactions-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_database_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-tran-database-transactions-transact-sql?view=sql-server-ver16)
- [Blocked process threshold](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/blocked-process-threshold-server-configuration-option?view=sql-server-ver16)
- [KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
