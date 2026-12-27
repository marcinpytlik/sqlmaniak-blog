---
title: "SPIDs from 0 to 50 in SQL Server – is this really a system session?"
date: 2026-12-27T19:35:00+01:00
draft: true
translationKey: "sql-server-spid-0-50"
slug: "sql-server-spid-0-50"
description: "How to identify a system session, diagnose SPID 26, and interpret blocking_session_id correctly in SQL Server 2022."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "SPID", "DMV", "Blocking", "Wait Statistics", "Troubleshooting", "DBA"]
---

## SPID 26. What is this session actually doing?

Imagine a performance incident. The administrator opens a diagnostic window and notices SPID 26 in the list of waits.

The first reaction: surely that is a system session. Numbers up to 50 are reserved for SQL Server, and user sessions start at 51.

This is a common rule of thumb, but it is insufficient for diagnosing modern SQL Server versions. Internal sessions can also have identifiers greater than 50.

Instead of guessing from the number, let's check what the database engine knows about the session.

## 1. SPID, session_id, request_id and task

SPID is the historical name for a SQL Server session identifier. Modern DMVs expose it in the `session_id` column. A SPID is not a Windows process ID, thread ID, or transaction identifier.

```sql
SELECT @@SPID AS CurrentSessionId;
```

Important distinctions:

| Concept | What it identifies |
|---|---|
| `session_id` | A database engine session |
| `request_id` | A particular request within a session |
| Task / worker | A unit of work / execution resource in the engine |
| `transaction_id` | A transaction |

A session can exist without an active request, and one request can involve multiple tasks, for example during parallel execution. A session number can also be reassigned to another connection after the previous session ends. This is why an incident report should record not only the SPID but also the time, instance and `login_time`.

## 2. Why is the 0–50 range insufficient?

When a SQL Server instance starts, it creates internal sessions and background tasks that support the engine. These include work related to checkpoints, writing the transaction log, memory management, deadlock detection and database recovery.

I would not, however, create a mapping such as “SPID 26 = always Log Writer”. There is no universal, documented mapping of every number from 0 to 50 that is independent of version and configuration.

In SQL Server 2022, the correct criterion is `sys.dm_exec_sessions.is_user_process`:

- `0` – a system session;
- `1` – a user session (including application, service account or job connections).

Let's check both groups on our own instance.

```sql
SELECT s.session_id,
       s.is_user_process,
       s.status,
       s.login_name,
       s.login_time,
       r.request_id,
       r.status AS request_status,
       r.command,
       r.wait_type
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r
    ON r.session_id = s.session_id
WHERE s.is_user_process = 0
   OR s.session_id BETWEEN 0 AND 50
ORDER BY s.is_user_process, s.session_id, r.request_id;
```

The query returns observed sessions numbered 0–50 and all visible system sessions, including those with higher identifiers. It does not guarantee a row for every number. Nor does it guarantee that every instance will expose a system session above 50.

A quick test of the old rule is also useful:

```sql
SELECT
    s.is_user_process,
    CASE WHEN s.session_id <= 50
         THEN '0-50' ELSE '>50' END AS SessionIdRange,
    COUNT_BIG(*) AS SessionCount
FROM sys.dm_exec_sessions AS s
GROUP BY s.is_user_process,
         CASE WHEN s.session_id <= 50
              THEN '0-50' ELSE '>50' END;
```

It is worth running this on different instances, after startup and under normal workloads. I do not assume the result in advance.

### DBA cheat sheet: common system tasks and their purpose

Look for the actual operation in `command` and the context of the wait. The following glossary describes mechanisms you may encounter in background processes and tasks. The function names refer to engine mechanisms, not guaranteed `command` values or specific SPIDs.

| Engine task / function | Responsibility | Example diagnostic signal |
|---|---|---|
| Log Writer | Writes transaction log records to storage in accordance with WAL | `LOGMGR_QUEUE` – waiting for work; `WRITELOG` on requests waiting for a log flush |
| Checkpoint | Initiates writes of modified data pages to limit recovery work | `CHECKPOINT_QUEUE`; `SLEEP_BPOOL_FLUSH` during I/O throttling |
| Lazy Writer | Maintains available memory buffers, evicting cached pages and writing dirty pages as necessary | `LAZYWRITER_SLEEP` |
| Ghost Cleanup | Physically removes records marked as deleted when no longer needed | `ghost_record_count` in `sys.dm_db_index_physical_stats` for the chosen object |
| Lock Monitor / Deadlock Monitor | Detects blocking cycles and selects a deadlock victim | `REQUEST_FOR_DEADLOCK_SEARCH` |
| Resource Monitor | Observes resource conditions, especially memory pressure, and signals changes to the engine | `sys.dm_os_process_memory`, `sys.dm_os_sys_memory` |
| On-demand system tasks | Carry out internal work requested by the engine | `ONDEMAND_TASK_QUEUE` |
| XE Dispatcher | Processes Extended Events buffers and routes data to asynchronous targets | `XE_DISPATCHER_WAIT` |
| XE Timer | Handles internal Extended Events timing mechanisms | `XE_TIMER_EVENT` – internal wait type, not independently interpretable |
| Service Broker Transmitter | Handles transmission of Service Broker messages over transport connections | `BROKER_TRANSMITTER` |
| Recovery / Redo | Replays log changes during recovery; in an AG also on the secondary replica | Database state, Error Log and, for AGs, redo metrics |

When examining ghost records, restrict physical index statistics to a relevant object and choose the scan mode carefully; a broad DETAILED scan can be expensive, and the count may be unavailable in LIMITED mode.

Not every mechanism is represented by a single session. Some have multiple tasks; others run periodically or depend on enabled instance features. For example, an AG carries out redo on a secondary replica; that architecture should not be attributed to an FCI alone.

### Generate your own SPID 0–50 map

The script below returns exactly 51 rows, one for each number from 0 to 50. It displays the visible session type, the first available request by request_id, the number of visible requests, and the actual observed operation and wait. If there are multiple requests, use the more detailed diagnostics in section 3.

```sql
;WITH SessionNumbers AS
(
    SELECT CONVERT(smallint, 0) AS SessionId
    UNION ALL
    SELECT CONVERT(smallint, SessionId + 1)
    FROM SessionNumbers
    WHERE SessionId < 50
)
SELECT n.SessionId AS SPID,
       CASE
           WHEN s.session_id IS NULL THEN 'NOT VISIBLE'
           WHEN s.is_user_process = 0 THEN 'SYSTEM'
           WHEN s.is_user_process = 1 THEN 'USER'
           ELSE 'UNKNOWN'
       END AS SessionType,
       s.status AS SessionStatus,
       r.command AS ObservedCommand,
       r.wait_type AS ObservedWait,
       r.request_id AS SampleRequestId,
       COALESCE(r.VisibleRequestCount, 0) AS VisibleRequestCount,
       DB_NAME(r.database_id) AS RequestDatabase,
       s.login_time,
       @@SERVERNAME AS ServerName,
       SERVERPROPERTY('ProductVersion') AS ProductVersion,
       SYSDATETIMEOFFSET() AS CapturedAt
FROM SessionNumbers AS n
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = n.SessionId
OUTER APPLY
(
    SELECT TOP (1)
           er.request_id, er.command, er.wait_type, er.database_id,
           COUNT_BIG(*) OVER () AS VisibleRequestCount
    FROM sys.dm_exec_requests AS er
    WHERE er.session_id = s.session_id
    ORDER BY er.request_id
) AS r
ORDER BY n.SessionId
OPTION (MAXRECURSION 100);
```

`NOT VISIBLE` means only that we cannot see a DMV row at that moment; it does not prove that the number is permanently reserved or unused. This also applies to SPID 0. Keep the result with the instance version and measurement time rather than treating it as a standard SQL Server map.

To inventory all visible system processes, including those above SPID 50, use the earlier query with `is_user_process = 0`. Together, these two views provide a practical cheat sheet for a particular instance.

## 3. SPID 26 – step-by-step diagnostics

The following read-only queries are intended for SQL Server 2022. Change the specified identifier to the session you are actually observing. Full visibility into the relevant DMVs on this version of SQL Server requires the server-level `VIEW SERVER PERFORMANCE STATE` permission.

**First, the session:**

```sql
DECLARE @SessionId smallint = 26;

SELECT SYSDATETIMEOFFSET() AS captured_at,
       @@SERVERNAME AS server_name,
       s.session_id,
       s.is_user_process,
       s.login_time,
       s.login_name,
       s.host_name,
       s.program_name,
       s.status,
       s.open_transaction_count,
       s.last_request_start_time,
       s.last_request_end_time
FROM sys.dm_exec_sessions AS s
WHERE s.session_id = @SessionId;
```

We now know whether the engine classifies it as a system session. A missing result may mean the session has ended or the diagnostic account lacks the necessary permissions. The host or application name is not independent proof of identity.

**Next, active requests and SQL text:**

```sql
DECLARE @SessionId smallint = 26;

SELECT r.session_id,
       r.request_id,
       DB_NAME(r.database_id) AS database_name,
       r.status,
       r.command,
       r.wait_type,
       r.wait_time AS wait_ms,
       r.wait_resource,
       r.blocking_session_id,
       r.cpu_time AS cpu_ms,
       r.total_elapsed_time AS elapsed_ms,
       st.text AS batch_text
FROM sys.dm_exec_requests AS r
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE r.session_id = @SessionId
ORDER BY r.request_id;
```

`OUTER APPLY` preserves the request row even when the query text is unavailable. An internal request does not necessarily have T-SQL text that can be shown to users. `batch_text` is the available text of the entire batch, not necessarily the individual statement currently executing.

The absence of a request does not imply the absence of a session or an open transaction.

**Finally, check who is waiting for whom:**

```sql
DECLARE @SessionId smallint = 26;

SELECT w.session_id AS waiting_session_id,
       w.exec_context_id,
       w.wait_type,
       w.wait_duration_ms,
       w.blocking_session_id,
       w.resource_description,
       b.is_user_process AS blocker_is_user_process
FROM sys.dm_os_waiting_tasks AS w
LEFT JOIN sys.dm_exec_sessions AS b
    ON b.session_id = w.blocking_session_id
WHERE w.session_id = @SessionId
   OR w.blocking_session_id = @SessionId
ORDER BY w.wait_duration_ms DESC;
```

The view shows waiting tasks, not a list of unique sessions. One session may appear in several rows. The collected indicators are a current observation rather than the history of the entire incident. For a transient issue, take several samples and correlate them with the time of the reported problem.

In production, protect diagnostic data: SQL text, host names and logins may contain sensitive information.

## 4. SPID 0 in the blocking_session_id column

Distinguish a session number from the special values returned by `sys.dm_exec_requests.blocking_session_id`. In SQL Server 2022:

| Value | Meaning |
|---:|---|
| `0` or `NULL` | No identified blocking session, or it cannot be identified |
| `-2` | The resource belongs to an orphaned distributed transaction |
| `-3` | The resource belongs to a deferred recovery transaction |
| `-4` | The blocking latch owner cannot currently be identified |
| `-5` | The owner is not tracked for this type of latch; the value alone does not indicate a fault |
| positive number | Identifier of the session indicated as blocking |

If I see `blocking_session_id = 0`, I do not interpret it as “a system session numbered zero is blocking my database”. Likewise, `-2` is not a normal user session that can be terminated in the same way as an ordinary connection.

## 5. What can a system session wait mean?

Internal sessions perform work essential to the database engine. For example, a checkpoint initiates writes of modified data pages to disk, the log writer handles writes to the transaction log, and the lock monitor participates in deadlock detection.

The presence of a long wait in a background process is not in itself proof of a problem. Some tasks periodically wait for more work; others wait for asynchronous operations to complete.

If users are actually affected, I check the resource on which the session is waiting, the duration, and the number of affected requests. I correlate these with wait deltas, I/O latency, database recovery state, the Error Log and XE events.

I do not look for a way to remove the system session. I look for the reason the engine's work cannot progress.

## 6. Should we use KILL?

If `is_user_process = 0`, I do not try to terminate the session using `KILL`. SQL Server does not allow system processes to be terminated that way.

If `is_user_process = 1`, that still does not automatically authorize terminating the session. First confirm its identity, owner, transaction, dependencies and the impact on the service.

Especially in environments with large databases, rolling back changes may be expensive and time-consuming. The reuse of a SPID after an old session ends creates another risk if someone repeats the command without checking the current identity.

When an approved user session has previously been deliberately terminated, rollback progress can be read using `KILL <session_id> WITH STATUSONLY`. This does not terminate another session or initiate a rollback.

## Summary

SPID 26 has no universal meaning. A SPID greater than 50 is not automatically a user connection. And zero in the blocking session column is different from a SPID number.

For a DBA, the number is a starting point. I use `is_user_process` for classification, requests for activity, and tasks and resources to investigate the origin of a wait.

The key principle:

> Do not diagnose SQL Server based on a session number. Diagnose the actual work performed by the engine.

### Related SQLManiak articles

- [Wait Statistics – Where to start diagnosing SQL Server performance](https://sqlmaniak.blog/en/posts/wait-statistics-sql-server/)
- [Blocking, Lock Waits, and Timeouts](https://sqlmaniak.blog/en/posts/blocking-lock-waits-timeouts/)

### Documentation

- [Microsoft Learn – sys.dm_exec_sessions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-sessions-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_waiting_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-waiting-tasks-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sp_who](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-who-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Thread and task architecture guide](https://learn.microsoft.com/en-us/sql/relational-databases/thread-and-task-architecture-guide?view=sql-server-ver16)
- [Microsoft Learn – Understand and resolve SQL Server blocking problems](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [Microsoft Learn – sys.dm_os_wait_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-wait-stats-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Ghost cleanup process guide](https://learn.microsoft.com/en-us/sql/relational-databases/ghost-record-cleanup-process-guide?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-tasks-transact-sql?view=sql-server-ver16)
