---
title: "Idempotente Datenmigration: ein Skript, das man ein zweites Mal ausführen kann"
date: 2026-12-23T08:00:00+01:00
slug: "idempotente-datenmigration"
description: "Wie man Datenmigrationen so gestaltet, dass sie nach einem Fehler, Neustart oder Prozessabbruch sicher fortgesetzt werden können."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - Idempotenz
  - Datenmigration
  - Schema-Evolution
  - Datenbank-DevOps
draft: false
---

# Idempotente Datenmigration: ein Skript, das man ein zweites Mal ausführen kann

Eine lang laufende Migration wird früher oder später unterbrochen.

Netzwerkprobleme, Failover, Timeout, Prozessneustart — der Grund ist weniger wichtig als die Antwort auf folgende Frage:

> Kann ich den Prozess erneut ausführen?

## Die falsche Variante

```sql
INSERT dbo.CustomerAddress (...)
SELECT ...
FROM dbo.Customer;
```

Eine zweite Ausführung kann Duplikate erzeugen.

## Die idempotente Variante

```sql
INSERT dbo.CustomerAddress
(
    CustomerId, AddressType, AddressLine1
)
SELECT
    c.CustomerId, 'PRIMARY', c.AddressLine1
FROM dbo.Customer AS c
WHERE NOT EXISTS
(
    SELECT 1
    FROM dbo.CustomerAddress AS a
    WHERE a.CustomerId = c.CustomerId
      AND a.AddressType = 'PRIMARY'
);
```

## Checkpoint

Bei einer Migration in Batches sollte der Fortschritt gespeichert werden.

```sql
CREATE TABLE migration.Progress
(
    MigrationName sysname NOT NULL PRIMARY KEY,
    LastKey bigint NULL,
    UpdatedAt datetime2(0) NOT NULL
);
```

## Eine Transaktion pro Batch

Die gesamte Migration muss nicht in einer einzigen, mehrere Stunden dauernden Transaktion ausgeführt werden.

Kleine Transaktionen:

- begrenzen die Nutzung des Transaktionsprotokolls,
- verkürzen die Rollback-Dauer,
- erleichtern den Neustart,
- verkürzen die Sperrdauer.

## Datenabgleich (Reconciliation)

Idempotenz entbindet nicht von der Validierung.

Nach jeder Phase sollten folgende Aspekte abgeglichen werden:

- Anzahl der Datensätze,
- Prüfsummen, wo sie sinnvoll sind,
- fehlende Schlüssel,
- Duplikate,
- Konvertierungsfehler.

## Zusammenfassung

Ein gutes Migrationsskript geht davon aus, dass es unterbrochen wird.

Die sicherste Migration ist eine, die sich fortsetzen lässt, ohne darüber spekulieren zu müssen, was bereits geschehen ist.
