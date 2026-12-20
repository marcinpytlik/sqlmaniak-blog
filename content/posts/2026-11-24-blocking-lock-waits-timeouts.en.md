---
title: "Blocking, Lock Waits, and Timeouts — How to Interpret Them Together"
date: 2026-11-24T08:00:00+01:00
slug: blocking-lock-waits-timeouts
tags: [SQLServer, Blocking, Locks, Performance, DBA]
categories: [SQL Server]
draft: false
description: "How to correlate blocking, lock waits, and lock timeouts in SQL Server to distinguish normal contention from a problem that requires intervention."
---

Blocking is a normal part of SQL Server operation.

The fact that one session waits for another is not, by itself, a problem. It becomes a problem when the duration of the wait and its impact on the system exceed acceptable limits.

## Active blocking

```sql
SELECT
    r.session_id,
    r.blocking_session_id,
    DB_NAME(r.database_id) AS DatabaseName,
    r.wait_type,
    r.wait_time,
    r.wait_resource
FROM sys.dm_exec_requests AS r
WHERE r.blocking_session_id <> 0
ORDER BY r.wait_time DESC;
```

This shows what is happening **right now**. It does not tell you how frequently the issue occurs.

## Lock waits

```sql
SELECT
    wait_type,
    waiting_tasks_count,
    wait_time_ms
FROM sys.dm_os_wait_stats
WHERE wait_type LIKE N'LCK_M_%'
ORDER BY wait_time_ms DESC;
```

The most useful measure is the delta over a defined time interval.

## Lock timeout

```sql
SET LOCK_TIMEOUT 5000;
```

The request will fail after waiting five seconds for a lock. Monitoring active blocking alone may therefore fail to reveal the full impact on the application.

## Correlate three things

- the duration and number of active blocking incidents,
- the increase in `LCK_M_*` waits,
- the number of timeouts observed by the application or through Extended Events.

## Do not kill sessions automatically

`KILL` may remove the symptom while triggering an expensive rollback. First examine the transaction and the business impact.

## Summary

A level-headed DBA does not alert on every blocking incident.

They alert on blocking that has a measurable impact on the system and its users.
