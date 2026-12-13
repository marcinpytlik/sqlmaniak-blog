---
title: "Query Store before changing the compatibility level — preparing a safe migration"
date: 2026-09-29
slug: query-store-before-compatibility-level-change
description: "Using Query Store to establish a baseline before changing the compatibility level and detect query plan regressions after SQL Server migration."
tags: [SQLServer, QueryStore, CompatibilityLevel, Migration, Performance]
categories: [SQL Server]
draft: false
---

Changing the database compatibility level can change how queries are optimized.

Query Store lets you compare query behavior before and after the change.

## Enable Query Store

```sql
ALTER DATABASE [TwojaBaza]
SET QUERY_STORE = ON;
GO

ALTER DATABASE [TwojaBaza]
SET QUERY_STORE
(
    OPERATION_MODE = READ_WRITE,
    QUERY_CAPTURE_MODE = AUTO,
    MAX_STORAGE_SIZE_MB = 2048,
    INTERVAL_LENGTH_MINUTES = 15,
    CLEANUP_POLICY =
    (
        STALE_QUERY_THRESHOLD_DAYS = 30
    )
);
GO
```

## Check its state

```sql
SELECT
    actual_state_desc,
    desired_state_desc,
    current_storage_size_mb,
    max_storage_size_mb,
    readonly_reason,
    query_capture_mode_desc
FROM sys.database_query_store_options;
```

## How long should you collect the baseline?

A representative baseline should cover:

- normal working days,
- peak periods,
- overnight processes,
- month-end closing,
- ETL,
- periodic reports.

## Change the compatibility level

```sql
ALTER DATABASE [TwojaBaza]
SET COMPATIBILITY_LEVEL = 160;
```

Treat the change as a separate stage, after testing and with a rollback plan prepared.

## Force a previous plan

```sql
EXEC sys.sp_query_store_force_plan
    @query_id = 123,
    @plan_id = 456;
```

Plan forcing can help stabilize performance, but it should be monitored and documented.

## Migration plan

1. Enable Query Store.
2. Verify its configuration.
3. Collect a representative baseline.
4. Record the list of critical queries.
5. Run a test.
6. Change the compatibility level.
7. Monitor regressions.
8. Stabilize critical queries.
9. Document plan forcing.
10. Implement permanent fixes.

## Summary

Query Store does not eliminate risk, but it replaces guesswork with data analysis.

A careful DBA does not change the compatibility level without a point of reference.

First, establish a baseline.
