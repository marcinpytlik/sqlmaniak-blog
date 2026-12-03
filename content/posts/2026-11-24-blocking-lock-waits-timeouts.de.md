---
title: "Blocking, Lock Waits und Timeouts — gemeinsam richtig interpretieren"
date: 2026-11-24T08:00:00+01:00
slug: blocking-lock-waits-timeouts
tags: [SQLServer, Blocking, Locks, Performance, DBA]
categories: [SQL Server]
draft: false
description: "Wie man Blocking, Lock Waits und Lock Timeouts in SQL Server korreliert, um normale Sperrkonflikte von eingriffsbedürftigen Problemen zu unterscheiden."
---

Blocking gehört zum normalen Betrieb von SQL Server.

Dass eine Sitzung auf eine andere wartet, ist für sich genommen noch kein Problem. Kritisch wird es, wenn die Wartezeit und die Auswirkungen auf das System ein akzeptables Maß überschreiten.

## Aktuelles Blocking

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

Diese Abfrage zeigt die Situation **im Moment**. Sie sagt noch nichts darüber aus, wie häufig das Problem auftritt.

## Lock Waits

```sql
SELECT
    wait_type,
    waiting_tasks_count,
    wait_time_ms
FROM sys.dm_os_wait_stats
WHERE wait_type LIKE N'LCK_M_%'
ORDER BY wait_time_ms DESC;
```

Am aussagekräftigsten ist die Differenz der Werte über ein festgelegtes Zeitintervall.

## Lock Timeout

```sql
SET LOCK_TIMEOUT 5000;
```

Die Anforderung wird nach fünf Sekunden Wartezeit auf eine Sperre mit einem Fehler beendet. Eine reine Überwachung aktiver Blockierungen zeigt daher möglicherweise nicht die vollständigen Auswirkungen auf die Anwendung.

## Drei Dinge korrelieren

- Dauer und Anzahl aktiver Blockierungen,
- Zuwachs der Waits vom Typ `LCK_M_*`,
- Anzahl der Timeouts in der Anwendung oder in Extended Events.

## Sitzungen nicht automatisch beenden

`KILL` kann zwar das Symptom beseitigen, gleichzeitig aber einen aufwendigen Rollback auslösen. Zuerst sollten die Transaktion und ihre geschäftlichen Auswirkungen untersucht werden.

## Zusammenfassung

Ein besonnener DBA löst nicht bei jeder Blockierung einen Alarm aus.

Ein Alarm ist sinnvoll, wenn Blocking messbare Auswirkungen auf das System und seine Benutzer hat.
