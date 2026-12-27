---
title: "How to Save Stored Procedure Results to a Table in SQL Server: INSERT EXEC and Its Pitfalls"
date: 2026-12-27T21:50:00+01:00
draft: true
translationKey: "sql-server-capture-procedure-results"
slug: "sql-server-save-stored-procedure-results"
description: "INSERT SELECT, INSERT EXEC, SELECT INTO, table variables, dynamic SQL, and result set contracts in SQL Server."
categories: ["SQL Server"]
tags: ["SQL Server 2022","T-SQL","Stored procedures","INSERT EXEC","TempDB","DBA"]
---

## A procedure returns data. What next?

Sometimes we need the result of a stored procedure in a table rather than an application or the SSMS results grid, for further analysis, reporting, monitoring, or a historical snapshot.

INSERT INTO … EXEC seems an obvious answer. But is it always the right solution? What happens if a procedure starts returning an extra SELECT or calls another INSERT EXEC?

The choice depends on whether we control the source code, whether the result is temporary, and whether it needs to be persisted.

## 1. Set up the lab

The examples target SQL Server 2019/2022. Create and select a new, empty lab database in SSMS, then execute the blocks in order using one connection. Do not execute them in production. All data is fictional. GO separates batches in SSMS/sqlcmd; it is not T-SQL syntax. Use a fresh database and session for a repeat run; the code does not replace existing objects.

```sql
CREATE SCHEMA CaptureLab;
GO

CREATE TABLE CaptureLab.Customer
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL,
    IsActive bit NOT NULL
);

INSERT INTO CaptureLab.Customer (CustomerId, CustomerName, IsActive)
VALUES (1, N'Ada', 1), (2, N'Max', 0), (3, N'Iga', 1);

CREATE TABLE CaptureLab.CustomerSnapshot
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL,
    CapturedAtUtc datetime2(7) NOT NULL
);
GO
```

There are two active customers and one inactive customer. The second table stores snapshots.

## 2. INSERT INTO … SELECT: the simplest case

If the procedure executes the query itself and we know the destination table, there is no need to return data just to capture it later.

```sql
CREATE PROCEDURE CaptureLab.SaveActiveCustomers
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CapturedAtUtc datetime2(7) = SYSUTCDATETIME();

    INSERT INTO CaptureLab.CustomerSnapshot
        (CustomerId, CustomerName, CapturedAtUtc)
    SELECT CustomerId, CustomerName, @CapturedAtUtc
    FROM CaptureLab.Customer
    WHERE IsActive = 1;
END;
GO
EXEC CaptureLab.SaveActiveCustomers;

SELECT CustomerId, CustomerName, CapturedAtUtc
FROM CaptureLab.CustomerSnapshot
ORDER BY CustomerId;
GO
```

The first execution should insert two rows with one UTC timestamp. Subsequent executions append another snapshot; this is not idempotent. In a real process I would design a RunId, a unique key appropriate to the purpose, and retry handling.

This approach gives us an explicit column contract, the ability to enforce constraints, and control over persistence at the source.

## 3. INSERT INTO … EXEC: when the procedure already exists

What if an existing procedure returns a result set and we cannot or do not want to redesign it?

```sql
CREATE PROCEDURE CaptureLab.GetCustomers
    @IsActive bit
AS
BEGIN
    SET NOCOUNT ON;
    PRINT N'Reading customers';

    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive;
END;
GO

CREATE TABLE #Captured
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO #Captured (CustomerId, CustomerName)
EXEC CaptureLab.GetCustomers @IsActive = 1;

SELECT CustomerId, CustomerName
FROM #Captured ORDER BY CustomerId;
GO
```

Expect two rows, Ada and Iga. PRINT does not prevent INSERT EXEC: it emits an informational message, not a tabular result set. SET NOCOUNT ON suppresses affected-row-count messages; it does not suppress SELECT results.

Columns are matched **by position**, not by name. Their count must match the target column list, and their values must be safely assignable to the destination types, taking length, precision, and NULL into account. Explicit column lists should be a habit. Implicit conversion is not a compatibility guarantee.

## 4. Determine the result contract before creating the table

SQL Server can analyse the metadata of the first result set without executing the procedure.

```sql
EXEC sys.sp_describe_first_result_set
    @tsql = N'EXEC CaptureLab.GetCustomers @IsActive = @p;',
    @params = N'@p bit';

SELECT column_ordinal, name, system_type_name, is_nullable,
       error_number, error_message
FROM sys.dm_exec_describe_first_result_set_for_object
    (OBJECT_ID(N'CaptureLab.GetCustomers'), 0)
ORDER BY column_ordinal;
GO
```

Inspect ordinal, type, and nullability. This is a starting point for the table definition, not a complete contract test. Metadata covers the first possible result set. Procedures creating temporary tables or constructing dynamic SQL that cannot be determined statically may resist description. Different IF/ELSE paths can produce metadata conflicts. Test real parameters and executions too.

WITH RESULT SETS can declare an expected shape for a standalone EXEC, but it is not permitted in INSERT EXEC.

## 5. Two result sets: an often overlooked pitfall

INSERT EXEC does not necessarily require exactly one SELECT. Multiple returned result sets may be inserted if each is compatible with the target.

```sql
CREATE PROCEDURE CaptureLab.GetTwoSets
AS
BEGIN
    SET NOCOUNT ON;
    SELECT 10 AS CustomerId, CAST(N'First' AS nvarchar(100)) AS CustomerName;
    SELECT 20 AS AnotherId, CAST(N'Second' AS nvarchar(100)) AS AnotherName;
END;
GO

CREATE TABLE #TwoSets
(
    Id int NOT NULL,
    Name nvarchar(100) NOT NULL
);

INSERT INTO #TwoSets (Id, Name)
EXEC CaptureLab.GetTwoSets;

SELECT Id, Name FROM #TwoSets ORDER BY Id;
GO
```

Expect two rows: 10/First and 20/Second. The second result set has different column names, yet mapping is positional. An extra SELECT can therefore silently change the meaning of captured data; if it returns an incompatible result set, the statement can fail.

For a production procedure API consumed through INSERT EXEC, I define a single stable data result set. Diagnostic information belongs in a separate channel, not incidental SELECT statements.

## 6. Error 8164: nested INSERT EXEC

Suppose one procedure captures another and we try to capture its output as well.

```sql
CREATE PROCEDURE CaptureLab.GetViaCapture
AS
BEGIN
    SET NOCOUNT ON;
    CREATE TABLE #InnerCapture
    (
        CustomerId int NOT NULL,
        CustomerName nvarchar(100) NOT NULL
    );

    INSERT INTO #InnerCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetCustomers @IsActive = 1;

    SELECT CustomerId, CustomerName FROM #InnerCapture;
END;
GO

CREATE TABLE #OuterCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

BEGIN TRY
    INSERT INTO #OuterCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetViaCapture;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,
           ERROR_MESSAGE() AS ErrorMessage,
           XACT_STATE() AS TransactionState;
END CATCH;
GO
```

Expect error 8164: an active INSERT EXEC cannot initiate another INSERT EXEC in the same local execution chain. Nested EXEC calls themselves are allowed; the restriction concerns capture.

Error 3915 is another limitation: ROLLBACK inside code executed through INSERT EXEC is prohibited. A procedure with side effects and its own transaction handling is not an ordinary SELECT. I would not work around 8164 with a loopback linked server: that introduces another connection, dependencies, blocking risk and different transaction semantics. Redesign the data interface instead.

## 7. Temporary table, table variable or SELECT INTO?

```sql
DECLARE @Customers TABLE
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO @Customers (CustomerId, CustomerName)
SELECT CustomerId, CustomerName
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM @Customers ORDER BY CustomerId;
GO

SELECT CustomerId, CustomerName
INTO #ActiveSnapshot
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM #ActiveSnapshot ORDER BY CustomerId;
GO
```

An ordinary table variable can also be the destination of INSERT EXEC. Do not confuse it with a table-valued parameter (TVP), which cannot be the target of that statement.

A table variable has batch or procedure scope. It may use tempdb and is not guaranteed to be memory-only. For larger sets, consider a #temp table, indexes and statistics. At compatibility level 150 or higher, deferred table variable compilation can improve the initial row-count estimate, but it does not provide column distribution statistics.

SELECT INTO creates and fills a table, which is convenient for one-off snapshots. For persistence, a permanent table such as CaptureLab.ActiveSnapshot could replace #ActiveSnapshot. Remember that SELECT INTO does not copy indexes, constraints or triggers. If the second phase fails, an empty table can remain unless an explicit transaction covers both steps. If the table already exists, use INSERT SELECT.

## 8. Dynamic SQL and sp_executesql

INSERT EXEC also works with parameterized dynamic SQL.

```sql
CREATE TABLE #DynamicCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

DECLARE @Statement nvarchar(max) =
    N'SELECT CustomerId, CustomerName
      FROM CaptureLab.Customer
      WHERE IsActive = @active;';

INSERT INTO #DynamicCapture (CustomerId, CustomerName)
EXEC sys.sp_executesql @Statement, N'@active bit', @active = 1;

SELECT CustomerId, CustomerName
FROM #DynamicCapture ORDER BY CustomerId;
GO
```

Pass values through sp_executesql parameters instead of concatenating user-supplied values into the statement. Dynamic identifiers need separate validation against allowed names and QUOTENAME. The result schema must still be predictable.

## 9. An inline table-valued function instead of a procedure

For read-only logic that we can redesign, an inline table-valued function is worth considering.

```sql
CREATE FUNCTION CaptureLab.ActiveCustomers(@IsActive bit)
RETURNS TABLE
AS
RETURN
(
    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive
);
GO

SELECT CustomerId, CustomerName
FROM CaptureLab.ActiveCustomers(1)
WHERE CustomerId > 1;

INSERT INTO CaptureLab.CustomerSnapshot
    (CustomerId, CustomerName, CapturedAtUtc)
SELECT CustomerId, CustomerName, SYSUTCDATETIME()
FROM CaptureLab.ActiveCustomers(1);
GO
```

It participates in an ordinary query: we can filter it, join it to other tables and use INSERT SELECT. It cannot replace a procedure performing data changes or operations prohibited in UDFs. Another option for multi-stage processing is an explicitly defined caller-created temporary table populated by a procedure, with its name, schema and session scope treated as a dependency.

## 10. What if we need the rows actually changed?

A separate SELECT does not necessarily identify the same rows changed by DML. OUTPUT INTO captures before and after values.

```sql
CREATE TABLE #ChangedCustomers
(
    CustomerId int NOT NULL,
    OldIsActive bit NOT NULL,
    NewIsActive bit NOT NULL
);

UPDATE CaptureLab.Customer
SET IsActive = 0
OUTPUT INSERTED.CustomerId, DELETED.IsActive, INSERTED.IsActive
INTO #ChangedCustomers (CustomerId, OldIsActive, NewIsActive)
WHERE CustomerId = 3 AND IsActive = 1;

SELECT CustomerId, OldIsActive, NewIsActive FROM #ChangedCustomers;
GO
```

Expect CustomerId = 3, OldIsActive = 1 and NewIsActive = 0. OUTPUT reflects the statement's results before triggers run; returned rows do not prove transaction commit. On error or rollback, do not treat these values as proof of durability. Persistent auditing requires an appropriate table and deliberate transaction design.

## 11. A DBA and developer cheat sheet

| Requirement | Mechanism |
|---|---|
| Save your own query | INSERT SELECT |
| Capture an existing procedure | INSERT EXEC, with a stable contract |
| Create a one-off table | SELECT INTO |
| Temporarily process large sets | #temp, after measurement and plan analysis |
| Small locally scoped set | Table variable, after measurement |
| Dynamic query | Parameterized sp_executesql, optionally INSERT EXEC |
| Reuse read-only logic | View or inline TVF |
| Values actually changed by DML | OUTPUT INTO |
| One value | OUTPUT parameter; RETURN typically conveys status |

When capturing sp_who2 or another administrative procedure, avoid building a long-term contract around an undocumented result shape. SQL Server diagnostics can often use documented DMVs such as sys.dm_exec_sessions and sys.dm_exec_requests.

The essential question is often not whether we can use INSERT EXEC, but whether a stored procedure is the right data source at all. For a procedure exposed as an application interface, a stable result schema matters as much as stable input parameters. Persistent snapshots also require retention, permissions, transaction-log capacity, retries and read consistency. Start with the simplest stable solution and introduce more complex mechanisms only when necessary.

## Microsoft Learn documentation

- [INSERT](https://learn.microsoft.com/en-us/sql/t-sql/statements/insert-transact-sql?view=sql-server-ver16)
- [EXECUTE](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/execute-transact-sql?view=sql-server-ver16)
- [sp_describe_first_result_set](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-describe-first-result-set-transact-sql?view=sql-server-ver16)
- [sys.dm_exec_describe_first_result_set_for_object](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-exec-describe-first-result-set-for-object-transact-sql?view=sql-server-ver16)
- [SELECT INTO](https://learn.microsoft.com/en-us/sql/t-sql/queries/select-into-clause-transact-sql?view=sql-server-ver16)
- [table (Transact-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/data-types/table-transact-sql?view=sql-server-ver16)
- [OUTPUT](https://learn.microsoft.com/en-us/sql/t-sql/queries/output-clause-transact-sql?view=sql-server-ver16)
- [Error 8164](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/database-engine-events-and-errors-8000-to-8999?view=sql-server-ver16)
- [Error 3915](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/database-engine-events-and-errors-3000-to-3999?view=sql-server-ver16)
- [Table variable deferred compilation](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-details?view=sql-server-ver16#table-variable-deferred-compilation)
- [sp_executesql](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-executesql-transact-sql?view=sql-server-ver16)
- [User-defined functions](https://learn.microsoft.com/en-us/sql/relational-databases/user-defined-functions?view=sql-server-ver16)

The examples were reviewed against documentation; the stated results are expected demonstration outcomes, not measurements from a running instance.
