-- SQLManiak: Find the table head blocker
-- Run in the affected database using an authorized diagnostic account.
-- Change dbo.BlockingLab to the real schema/table in Section 4.
-- Run Sections 1-3 in the same connection. No KILL; local #temp only.
-- Lab setup / A / B / cleanup examples are commented out.
-- Enable only in an empty isolated lab, in separate connections as described.
-- Protect SQL text, logins, and host names in output.

-- Section 1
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
GO

-- Section 2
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
GO

-- Section 3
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
GO

-- Section 4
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
GO

-- Section 5
SELECT TOP (100)
       request_session_id, resource_type,
       resource_description, resource_associated_entity_id,
       request_mode, request_status
FROM sys.dm_tran_locks
WHERE resource_database_id = DB_ID()
  AND resource_type IN (N'PAGE', N'RID')
  AND COALESCE(resource_associated_entity_id, 0) = 0
ORDER BY request_session_id, resource_type;
GO

-- Section 6
-- CREATE TABLE dbo.BlockingLab
-- (
--     Id int NOT NULL PRIMARY KEY CLUSTERED,
--     CounterValue int NOT NULL
-- );
-- INSERT INTO dbo.BlockingLab (Id, CounterValue)
-- VALUES (1, 0), (2, 0);
GO

-- Section 7
-- -- Session A: fresh lab connection
-- IF @@TRANCOUNT <> 0
--     THROW 50002, N'Use a fresh connection with no transaction.', 1;
-- 
-- BEGIN TRANSACTION;
-- UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 1 WHERE Id = 1;
-- SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
-- -- Leave the transaction open briefly for the lab. Do not disconnect.
GO

-- Section 8
-- -- Session B: another fresh lab connection
-- IF @@TRANCOUNT <> 0
--     THROW 50003, N'Use a fresh connection with no transaction.', 1;
-- 
-- SET LOCK_TIMEOUT 60000;
-- 
-- BEGIN TRY
--     BEGIN TRANSACTION;
--     UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 10 WHERE Id = 1;
--     ROLLBACK TRANSACTION;
-- END TRY
-- BEGIN CATCH
--     IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
--     SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
-- END CATCH;
-- 
-- SET LOCK_TIMEOUT -1;
GO

-- Section 9
-- -- Session A only, on the same connection used for the lab:
-- IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
-- SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
GO
