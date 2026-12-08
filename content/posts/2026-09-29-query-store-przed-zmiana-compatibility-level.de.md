---
title: "Query Store vor der Änderung des Kompatibilitätsgrads — eine sichere Migration vorbereiten"
date: 2026-09-29
slug: query-store-vor-kompatibilitaetsgrad-aenderung
description: "Mit Query Store vor der Änderung des Kompatibilitätsgrads eine Baseline erstellen und nach der SQL-Server-Migration Abfrageplanregressionen erkennen."
tags: [SQLServer, QueryStore, CompatibilityLevel, Migration, Performance]
categories: [SQL Server]
draft: false
---

Eine Änderung des Datenbank-Kompatibilitätsgrads kann beeinflussen, wie Abfragen optimiert werden.

Mit Query Store lässt sich das Verhalten von Abfragen vor und nach der Änderung vergleichen.

## Query Store aktivieren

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

## Zustand prüfen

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

## Wie lange sollte die Baseline erfasst werden?

Eine repräsentative Baseline sollte Folgendes abdecken:

- normale Arbeitstage,
- Spitzenlastzeiten,
- nächtliche Prozesse,
- Monatsabschlüsse,
- ETL,
- periodische Berichte.

## Kompatibilitätsgrad ändern

```sql
ALTER DATABASE [TwojaBaza]
SET COMPATIBILITY_LEVEL = 160;
```

Führe die Änderung als separaten Schritt nach den Tests und mit vorbereitetem Rollback-Plan durch.

## Einen früheren Plan erzwingen

```sql
EXEC sys.sp_query_store_force_plan
    @query_id = 123,
    @plan_id = 456;
```

Plan Forcing kann die Performance stabilisieren, sollte aber überwacht und dokumentiert werden.

## Migrationsplan

1. Query Store aktivieren.
2. Konfiguration überprüfen.
3. Eine repräsentative Baseline erfassen.
4. Kritische Abfragen auflisten.
5. Einen Test durchführen.
6. Den Kompatibilitätsgrad ändern.
7. Regressionen überwachen.
8. Kritische Abfragen stabilisieren.
9. Plan Forcing dokumentieren.
10. Dauerhafte Korrekturen umsetzen.

## Fazit

Query Store beseitigt das Risiko nicht, ersetzt aber Vermutungen durch Datenanalyse.

Ein umsichtiger DBA ändert den Kompatibilitätsgrad nicht ohne Vergleichsbasis.

Zuerst wird eine Baseline erstellt.
