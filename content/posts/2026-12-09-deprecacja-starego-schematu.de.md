---
title: "Wie lässt sich nachweisen, dass niemand das alte Schema mehr verwendet?"
date: 2026-12-09T08:00:00+01:00
slug: nachweisen-dass-altes-schema-ungenutzt-ist
description: "Ein praktischer Ansatz zur Stilllegung einer alten Tabelle, Spalte oder Sicht vor der Contract-Phase."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - Schema-Evolution
  - Stilllegung
  - Extended Events
  - Datenbank-DevOps
draft: false
---

# Wie lässt sich nachweisen, dass niemand das alte Schema mehr verwendet?

Der riskanteste Zeitpunkt einer Migration liegt nicht immer am Anfang.

Oft ist es der Moment, in dem ein altes Objekt entfernt wird.

## „Die Anwendung verwendet es nicht mehr“ reicht nicht aus

Das alte Schema kann weiterhin verwendet werden von:

- Berichten,
- ETL-Prozessen,
- manuell ausgeführten Skripten,
- Integrationen,
- BI-Werkzeugen,
- SQL-Agent-Jobs,
- älteren Anwendungsversionen.

## Statische Abhängigkeiten

```sql
SELECT
    OBJECT_SCHEMA_NAME(referencing_id) AS SchemaName,
    OBJECT_NAME(referencing_id) AS ObjectName,
    referenced_entity_name
FROM sys.sql_expression_dependencies
WHERE referenced_entity_name = N'LegacyOrders';
```

Das ist ein guter Anfang, erkennt aber weder dynamisches SQL noch Abfragen von außerhalb der Datenbank.

## Telemetrie der tatsächlichen Nutzung

Extended Events können helfen, Abfragen mit dem Namen des alten Objekts zu erfassen.

Ein Beispiel für die Filteridee:

```text
sql_text LIKE '%LegacyOrders%'
```

Dies ist kein perfekter Parser für Abhängigkeiten, hilft aber dabei, Belege aus dem produktiven Datenverkehr zu sammeln.

## Stilllegungszeitraum

Ein ausdrücklich festgelegter Zeitraum ist sinnvoll:

1. das Objekt als Legacy kennzeichnen,
2. seine Nutzung überwachen,
3. die Verantwortlichen der nutzenden Systeme kontaktieren,
4. einen Abschalttermin festlegen,
5. die Contract-Phase durchführen.

## Umbenennen als Alarm?

In einem kontrollierten Wartungsfenster kann man manchmal das Objekt umbenennen oder den Zugriff entziehen, um versteckte Verbraucher aufzudecken.

Das ist riskant und erfordert einen Plan zur schnellen Rücknahme.

## Fazit

Entferne ein altes Schema nicht nur deshalb, weil du glaubst, dass es nicht mehr verwendet wird.

Entferne es erst, wenn beobachtbare Belege zeigen, dass es nicht mehr Teil des Systems ist.