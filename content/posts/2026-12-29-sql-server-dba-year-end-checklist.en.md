---
title: "12 Things a DBA Should Check Before Entering 2027"
date: 2026-12-29T08:00:00+01:00
slug: sql-server-dba-year-end-checklist
description: "Year-end SQL Server DBA checklist: backup, restore, CHECKDB, jobs, capacity, Query Store, security, HA and documentation."
tags: [SQLServer, DBA, Checklist, Monitoring, Maintenance]
categories: [SQL Server]
draft: false
---

The end of the year is a good time to check more than whether SQL Server is running.

It is worth checking whether we are prepared for the moment when it stops running.

## 1. Latest backups

```sql
SELECT
    database_name,
    type,
    MAX(backup_finish_date) AS LastBackup
FROM msdb.dbo.backupset
GROUP BY database_name, type
ORDER BY database_name, type;
```

## 2. Restore test

A green backup job status is not a restore test. Perform an actual restore and measure how long it takes.

## 3. DBCC CHECKDB

Verify that CHECKDB is run for all important databases and that its results are monitored.

## 4. Failed jobs

Don't look only at the last day. Look for patterns and recurring errors.

## 5. Disabled jobs

Check that every disabled job has been disabled intentionally.

## 6. Free space

Check free space on volumes, the sizes of data files, log files and TempDB, and growth trends.

## 7. Autogrowth

Autogrowth should be a safeguard, not an everyday capacity management mechanism.

## 8. Query Store

Check its state, size, read-only reason, forced plans and known regressions.

## 9. Security

Review members of `sysadmin`, unused logins, service accounts and roles in critical databases.

## 10. HA/DR

Check the health of AGs, FCIs or log shipping, monitoring and whether the runbook is up to date.

## 11. SQL Server Error Log and alerts

Check whether errors previously considered transient are recurring and whether alerts reach the right people.

## 12. Documentation

Verify the restore procedure, contacts, dependencies, service accounts, application entry points and failover plan.

## Summary

It's not about twelve green checkmarks.

It's about deliberately confirming that the system is monitored, recoverable and understood.

A calm DBA ends the year with knowledge, not hope.