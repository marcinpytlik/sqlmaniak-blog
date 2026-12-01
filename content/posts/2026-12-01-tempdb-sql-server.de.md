---
title: "TempDB — Was du prüfen solltest, bevor Probleme entstehen"
date: 2026-12-01T08:00:00+01:00
slug: tempdb-sql-server
description: "Praktische TempDB-Checkliste für SQL Server: Dateien, Autogrowth, freier Speicher, Auslastung, Version Store und Warnsignale."
tags: [SQLServer, TempDB, Performance, DBA, Configuration]
categories: [SQL Server]
draft: false
---

TempDB wird von der gesamten SQL-Server-Instanz gemeinsam genutzt.

Wenn dort Probleme auftreten, können sich die Auswirkungen gleichzeitig in vielen Datenbanken bemerkbar machen.

## Dateien prüfen

```sql
SELECT
    file_id,
    name,
    type_desc,
    size * 8.0 / 1024 AS SizeMB,
    growth,
    is_percent_growth,
    physical_name
FROM tempdb.sys.database_files
ORDER BY file_id;
```

Achte auf die Anzahl der Datendateien, ihre Größen, die Autogrowth-Einstellungen und ihre Speicherorte.

## Aktuelle Speicherplatznutzung

```sql
SELECT
    SUM(user_object_reserved_page_count) * 8.0 / 1024 AS UserObjectsMB,
    SUM(internal_object_reserved_page_count) * 8.0 / 1024 AS InternalObjectsMB,
    SUM(version_store_reserved_page_count) * 8.0 / 1024 AS VersionStoreMB,
    SUM(unallocated_extent_page_count) * 8.0 / 1024 AS FreeSpaceMB
FROM tempdb.sys.dm_db_file_space_usage;
```

## Version Store

Wenn du Snapshot Isolation oder Read Committed Snapshot Isolation (RCSI) verwendest, solltest du den Version Store überwachen. Eine lange laufende Transaktion kann ältere Zeilenversionen deutlich länger aufbewahren, als du erwartest.

## Autogrowth

Autogrowth sollte eine Sicherheitsreserve sein und nicht der normale Mechanismus zur Bereitstellung von Speicherplatz.

## Zusammenfassung

TempDB-Probleme treten selten völlig „plötzlich“ auf. Meist gibt es vorher Warnsignale: steigende Speicherplatznutzung, Autogrowth-Ereignisse, lange Transaktionen, I/O-Druck oder eine zunehmende Belastung des Version Store.
